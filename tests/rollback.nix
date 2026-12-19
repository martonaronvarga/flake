{
  pkgs,
  self,
}: let
  scripts = map (host:
    pkgs.writeShellScript "${host}-rollback-test"
    self.nixosConfigurations.${host}.config.boot.initrd.systemd.services.btrfs-rollback.script) ["shade" "dusk" "gloam"];
in {
  name = "encrypted-root-rollback";
  requiredFeatures.kvm = false;
  nodes.machine = {pkgs, ...}: {
    virtualisation = {
      memorySize = 1024;
      emptyDiskImages = [512];
    };
    boot.supportedFilesystems = ["btrfs"];
    environment.systemPackages = [pkgs.btrfs-progs pkgs.cryptsetup];
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("printf 'disposable-test-key' > /tmp/key")
    machine.succeed("cryptsetup luksFormat --batch-mode /dev/vdb /tmp/key")
    machine.succeed("cryptsetup open /dev/vdb cryptroot --key-file /tmp/key")
    machine.succeed("mkfs.btrfs /dev/mapper/cryptroot")
    machine.succeed("mkdir -p /mnt")

    machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
    machine.succeed("btrfs subvolume create /mnt/persist; btrfs subvolume create /mnt/persist/cache")
    machine.succeed("touch /mnt/persist/cache/probe /mnt/persist/keep; btrfs subvolume snapshot -r /mnt/persist /mnt/check")
    machine.succeed("test -f /mnt/check/keep && test ! -e /mnt/check/cache/probe")
    machine.succeed("umount /mnt")

    for script in ${builtins.toJSON (map toString scripts)}:
        machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
        machine.succeed("btrfs subvolume create /mnt/root")
        machine.succeed("btrfs subvolume snapshot -r /mnt/root /mnt/root-blank")
        machine.succeed("btrfs subvolume create /mnt/root/nested")
        machine.succeed("btrfs subvolume create '/mnt/root/nested/with spaces'")
        machine.succeed("touch /mnt/root/discard /mnt/keep")
        machine.succeed("umount /mnt")
        machine.succeed(script)
        machine.fail("mountpoint -q /mnt")
        machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
        machine.succeed("test -f /mnt/keep && test ! -e /mnt/root/discard && test ! -e /mnt/root/nested")
        machine.succeed("touch /mnt/root/preserve-on-failure")
        machine.succeed("mkdir -p /tmp/rollback-bin && printf '%s\\n' '#!/bin/sh' 'if [ \"$1 $2\" = \"subvolume snapshot\" ]; then exit 75; fi' 'exec /run/current-system/sw/bin/btrfs \"$@\"' > /tmp/rollback-bin/btrfs && chmod +x /tmp/rollback-bin/btrfs")
        machine.succeed("umount /mnt")
        machine.fail("PATH=/tmp/rollback-bin:$PATH " + script)
        machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
        machine.succeed("test -f /mnt/root/preserve-on-failure && test ! -e /mnt/root-previous")
        machine.succeed("btrfs subvolume snapshot /mnt/root-blank /mnt/root-next && mv -T /mnt/root /mnt/root-previous")
        machine.succeed("umount /mnt")
        machine.fail("PATH=/tmp/rollback-bin:$PATH " + script)
        machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
        machine.succeed("test -f /mnt/root/preserve-on-failure && test ! -e /mnt/root-previous")
        machine.succeed("btrfs subvolume delete /mnt/root-blank")
        machine.succeed("umount /mnt")
        machine.fail(script)
        machine.fail("mountpoint -q /mnt")
        machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
        machine.succeed("test -f /mnt/root/preserve-on-failure")
        machine.succeed("touch /mnt/root-blank")
        machine.succeed("umount /mnt")
        machine.fail(script)
        machine.fail("mountpoint -q /mnt")
        machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
        machine.succeed("test -f /mnt/root/preserve-on-failure")
        machine.succeed("btrfs subvolume delete /mnt/root && rm /mnt/root-blank")
        machine.succeed("umount /mnt")
    machine.succeed("cryptsetup close cryptroot")
  '';
}
