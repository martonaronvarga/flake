{
  pkgs,
  self,
}: let
  shade = self.nixosConfigurations.shade.config.systemd.services;
  setup = pkgs.writeShellScript "cache-setup-test" ''
    set -eu
    ${shade.shade-cache-setup.script}
  '';
  initrd = self.nixosConfigurations.shade.config.boot.initrd.systemd.services;
  rollback = pkgs.writeShellScript "rollback-test" initrd.btrfs-rollback.script;
  rollbackHome = pkgs.writeShellScript "rollback-home-test" initrd.btrfs-home-rollback.script;
in {
  name = "encrypted-root-rollback";
  requiredFeatures.kvm = false;
  nodes.machine = {
    pkgs,
    lib,
    ...
  }: let
    jobNames = ["first" "second"];
  in {
    imports = [
      ../modules/nixos/services/restic-sftp.nix
      ../modules/nixos/services/removable-restic.nix
      ../hosts/dusk/services/backups.nix
      {
        options.age.secrets.restic-shade-password.path = lib.mkOption {
          type = lib.types.str;
          default = "/run/fixture-password";
        };
      }
    ];
    _module.args.inventory = lib.recursiveUpdate (import ../parts/inventory.nix) {
      backups.dedicatedShadeSftp = true;
    };
    services = {
      forgejo.dump.backupDir = "/persist/backups/forgejo";
      vaultwarden.backupDir = "/persist/backups/vaultwarden";
      restic.backups.first.repository = lib.mkForce "/var/lib/restic-fixture";
    };
    users = {
      groups.continuwuity = {};
      users = {
        continuwuity = {
          isSystemUser = true;
          group = "continuwuity";
        };
        usu.isNormalUser = true;
      };
    };
    boot.kernelParams = ["shade.rollback_home=1"];
    # Start these explicitly after provisioning the fixture.
    systemd.timers = lib.genAttrs ["backup-freshness" "restic-backups-shade-local-maintenance"] (_: {
      wantedBy = lib.mkForce [];
    });
    # Keep both jobs on the same lock. The first uses a local VM repository.
    local.backups.resticSftp = {
      repositories.fixture = {
        passwordFile = "/run/fixture-password";
        identityFile = "/run/fixture-key";
        inhibitSleep = true;
        target = {
          user = "fixture";
          host = "localhost";
          repositoryPath = "/fixture";
          hostKey = "fixture";
        };
      };
      jobs = lib.genAttrs jobNames (_: {
        enable = true;
        repository = "fixture";
        paths = ["/fixture"];
        timerConfig.OnActiveSec = "1d";
        timerConfig.RandomizedDelaySec = "0";
      });
    };
    systemd.services = lib.genAttrs jobNames (name: let
      helper = "restic-backups-${name}-sleep-inhibitor.service";
    in {
      requires = [helper];
      after = [helper];
      serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
    });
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
    with subtest("A queued job cannot inhibit sleep until it owns the repository"):
        machine.succeed("systemctl start first || { journalctl -u restic-backups-first-sleep-inhibitor; exit 1; }")
        machine.succeed("systemctl start --no-block second")
        machine.wait_until_succeeds("systemctl show -p ActiveState --value restic-backups-second-repository-lock.service | grep -x activating")
        machine.fail("systemctl is-active restic-backups-second-sleep-inhibitor.service")
        machine.succeed("systemctl stop first")
        machine.wait_for_unit("second.service")
        machine.succeed("systemctl is-active restic-backups-second-sleep-inhibitor.service")
        machine.succeed("systemctl stop second")
        machine.wait_until_succeeds("systemctl show -p ActiveState --value restic-backups-second-repository-lock.service | grep -x inactive")

    with subtest("A missing repository is initialized once and subsequent backups succeed"):
        machine.succeed("mkdir /fixture && touch /fixture/item && echo fixture > /run/fixture-password")
        machine.succeed("systemctl start restic-backups-first.service || { journalctl -u restic-backups-first; exit 1; }")
        machine.succeed("test -s /var/lib/restic-fixture/config")
        machine.succeed("systemctl start restic-backups-first.service")
        machine.succeed("restic --repo /var/lib/restic-fixture --password-file /run/fixture-password snapshots --latest 1 | grep /fixture")

    with subtest("Dusk can prune with its service credential and read the actual snapshot time"):
        repo = "/persist/backups/restic/shade"
        restic = f"restic --repo {repo} --password-file /run/fixture-password"
        machine.succeed("mkdir -p /persist/home/usu /persist/backups/{forgejo,vaultwarden}")
        machine.succeed("echo fixture > /persist/home/usu/file")
        machine.succeed(restic + " init && " + restic + " backup --host shade /persist/home/usu")
        machine.succeed("chown -R shade-backup:shade-backup " + repo)
        machine.succeed("systemctl start restic-backups-shade-local-maintenance.service")
        machine.succeed("echo ok > /persist/backups/forgejo/forgejo-dump-test.tar.zst")
        machine.succeed("echo ok > /persist/backups/vaultwarden/db.sqlite3")
        machine.succeed("systemctl start backup-freshness.service")
        metrics = "/var/lib/prometheus-node-exporter-textfiles/backup-freshness.prom"
        machine.succeed("grep '^shade_restic_last_success_seconds [1-9]' " + metrics)
        machine.succeed("grep '^forgejo_dump_last_success_seconds [1-9]' " + metrics)
        machine.fail("grep vaultwarden " + metrics)
        machine.succeed("touch /persist/backups/vaultwarden/.last-success")
        machine.succeed("systemctl start backup-freshness.service && grep '^vaultwarden_backup_last_success_seconds [1-9]' " + metrics)
        machine.succeed("test $(stat -c %a " + metrics + ") = 644")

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

    with subtest("Recreate an omitted cache without replacing populated directories"):
        machine.succeed("mkdir -p /persist && mount -o subvol=persist /dev/mapper/cryptroot /persist")
        machine.succeed("btrfs subvolume delete /persist/cache && mkdir /persist/cache && touch /persist/cache/keep")
        machine.fail("${setup}")
        machine.succeed("test -f /persist/cache/keep && rm /persist/cache/keep")
        machine.succeed("${setup}")
        machine.succeed("btrfs subvolume show /persist/cache && test -d /persist/cache/usu")
        machine.succeed("umount /persist")

    for volume, script in [("root", "${rollback}"), ("home", "${rollbackHome}")]:
      with subtest(f"Recover {volume} from snapshot failures and interrupted swaps"):
          machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
          machine.succeed(f"btrfs subvolume create /mnt/{volume}")
          machine.succeed(f"btrfs subvolume snapshot -r /mnt/{volume} /mnt/{volume}-blank")
          machine.succeed(f"btrfs subvolume create /mnt/{volume}/nested")
          machine.succeed(f"btrfs subvolume create '/mnt/{volume}/nested/with spaces'")
          machine.succeed(f"touch /mnt/{volume}/discard /mnt/keep")
          machine.succeed("umount /mnt")
          if volume == "home":
              machine.fail(script)
              machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
              machine.succeed("test -f /mnt/home/discard && mkdir -p /mnt/persist/home/usu && umount /mnt")
          machine.succeed(script)
          machine.fail("mountpoint -q /mnt")
          machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
          machine.succeed(f"test -f /mnt/keep && test ! -e /mnt/{volume}/discard && test ! -e /mnt/{volume}/nested")
          machine.succeed(f"touch /mnt/{volume}/preserve-on-failure")
          machine.succeed("mkdir -p /tmp/rollback-bin && printf '%s\\n' '#!/bin/sh' 'if [ \"$1 $2\" = \"subvolume snapshot\" ]; then exit 75; fi' 'exec /run/current-system/sw/bin/btrfs \"$@\"' > /tmp/rollback-bin/btrfs && chmod +x /tmp/rollback-bin/btrfs")
          machine.succeed("umount /mnt")
          machine.fail("PATH=/tmp/rollback-bin:$PATH " + script)
          machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
          machine.succeed(f"test -f /mnt/{volume}/preserve-on-failure && test ! -e /mnt/{volume}-previous")
          machine.succeed(f"btrfs subvolume snapshot /mnt/{volume}-blank /mnt/{volume}-next && mv -T /mnt/{volume} /mnt/{volume}-previous")
          machine.succeed("umount /mnt")
          machine.fail("PATH=/tmp/rollback-bin:$PATH " + script)
          machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
          machine.succeed(f"test -f /mnt/{volume}/preserve-on-failure && test ! -e /mnt/{volume}-previous")
          machine.succeed(f"btrfs subvolume delete /mnt/{volume}-blank")
          machine.succeed("umount /mnt")
          machine.fail(script)
          machine.fail("mountpoint -q /mnt")
          machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
          machine.succeed(f"test -f /mnt/{volume}/preserve-on-failure")
          machine.succeed(f"touch /mnt/{volume}-blank")
          machine.succeed("umount /mnt")
          machine.fail(script)
          machine.fail("mountpoint -q /mnt")
          machine.succeed("mount -o subvol=/ /dev/mapper/cryptroot /mnt")
          machine.succeed(f"test -f /mnt/{volume}/preserve-on-failure")
          machine.succeed(f"btrfs subvolume delete /mnt/{volume} && rm /mnt/{volume}-blank")
          machine.succeed("umount /mnt")
    machine.succeed("cryptsetup close cryptroot")
  '';
}
