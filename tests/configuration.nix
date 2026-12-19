{
  self,
  lib,
  pkgs,
}: let
  dusk = self.nixosConfigurations.dusk.config;
  gloam = self.nixosConfigurations.gloam.config;
  shade = self.nixosConfigurations.shade.config;
  home = shade.home-manager.users.usu;
  invariants = [
    (!lib.elem 22 dusk.networking.firewall.allowedTCPPorts)
    (!dusk.services.openssh.openFirewall)
    (lib.elem 22 dusk.networking.firewall.interfaces.wg0.allowedTCPPorts)
    (builtins.attrNames self.colmenaHive.nodes == ["dusk"])
    (lib.all (name:
      self.colmenaHive.nodes.${name}.pkgs.path
      == self.nixosConfigurations.${name}.pkgs.path
      && self.colmenaHive.nodes.${name}.pkgs.stdenv.hostPlatform.system == self.nixosConfigurations.${name}.pkgs.stdenv.hostPlatform.system)
    (builtins.attrNames self.colmenaHive.nodes))
    (!dusk.systemd.services.i2pd.serviceConfig.DynamicUser)
    (dusk.users.users.i2pd.uid == 150 && dusk.users.groups.i2pd.gid == 150)
    (!lib.elem "wg0" dusk.networking.firewall.trustedInterfaces)
    (!lib.elem 22 gloam.networking.firewall.allowedTCPPorts)
    (lib.elem 22 gloam.networking.firewall.interfaces.wg0.allowedTCPPorts)
    (!dusk.systemd.sockets.podman.enable && !dusk.systemd.services.podman.enable)
    (!lib.elem "podman" dusk.users.users.gitea-runner.extraGroups)
    dusk.networking.nftables.tables.ci-egress.enable
    (gloam.disko.devices.disk.main.content.partitions.root.content.type == "luks")
    (gloam.disko.devices.disk.main.content.partitions.swap.content.type == "luks")
    (home.wayland.windowManager.hyprland.package == null)
    (home.wayland.windowManager.hyprland.portalPackage == null)
    (shade.age.secrets.ttk-mail-password.path == "/run/agenix/ttk-mail-password")
    (shade.age.secrets.ttk-mail-password.owner == "usu")
    (shade.age.secrets.ttk-mail-password.mode == "0400")
    (lib.elem "/var/lib/martonaronvarga" dusk.local.backups.removable.paths)
    (builtins.hasAttr "/persist/cache" shade.disko.devices.disk.nvme.content.partitions.root.content.content.subvolumes)
    (home.xdg.cacheHome == "/persist/cache/usu/xdg")
    shade.systemd.services.shade-cache-clean.unitConfig.ConditionACPower
    (!(lib.elem "**/target" shade.services.restic.backups.shade-to-dusk.exclude))
    (lib.elem "/persist/home/usu/downloads" shade.local.backups.resticSftp.jobs.shade-to-dusk.exclude)
    (shade.networking.wg-quick.interfaces.wg0.mtu == 1360)
    (dusk.networking.wg-quick.interfaces.wg0.mtu == null)
    (lib.elem "/persist/home/usu/documents/backup/llm-downloads" shade.local.backups.resticSftp.jobs.shade-to-dusk.exclude)
    (lib.hasSuffix "/bin/dump-forgejo" dusk.systemd.services.forgejo-dump.serviceConfig.ExecStart)
    (lib.all (arg: !lib.hasPrefix "+" arg) dusk.systemd.services.forgejo.serviceConfig.ExecStartPre)
    (dusk.services.forgejo.dump.age == "7d")
    (lib.elem "shade.rollback_home=1" shade.boot.kernelParams)
    (!shade.services.logind.settings.Login.LidSwitchIgnoreInhibited)
    (!shade.security.pam.services.login.fprintAuth)
    (!shade.security.pam.services."polkit-1".fprintAuth)
    (home.systemd.user.services.hyprlock-session.Service.Type == "notify")
    (lib.all (name:
      shade.systemd.services.${name}.overrideStrategy
      == "asDropin"
      && lib.hasSuffix "/shade-lock-before-sleep" shade.systemd.services.${name}.serviceConfig.ExecStartPre) [
      "systemd-suspend"
      "systemd-hibernate"
      "systemd-hybrid-sleep"
      "systemd-suspend-then-hibernate"
    ])
    (lib.elem "btrfs-scrub-sleep-inhibitor@%i.service" shade.systemd.services."btrfs-scrub@".requires)
    (shade.systemd.services.prometheus-node-exporter.serviceConfig.AppArmorProfile == "node-exporter")
    (dusk.security.apparmor.policies.node-exporter.state == "enforce")
    (lib.all (arg: lib.elem arg shade.services.restic.backups.shade-to-dusk.extraBackupArgs) ["--no-scan" "--read-concurrency=1"])
    (lib.all (name: let
      unit = shade.systemd.services."restic-backups-${name}";
    in
      unit.serviceConfig.IOReadIOPSMax
      == "/dev/nvme0n1 120"
      && unit.serviceConfig.MemoryHigh == "1G"
      && lib.elem "shade-backup-drain.service" unit.after
      && lib.elem "shade-backup-drain.service" unit.wants)
    (lib.attrNames shade.services.restic.backups))
    (lib.elem "--retry-lock=1h" shade.services.restic.backups.shade-to-dusk.extraBackupArgs)
    (lib.elem "restic-backups-shade-to-dusk-repository-lock.service" shade.systemd.services.restic-backups-shade-to-dusk.requires)
    (shade.local.backups.resticSftp.jobs.shade-to-dusk-maintenance.enable
      -> lib.elem "restic-backups-shade-to-dusk-maintenance-repository-lock.service" shade.systemd.services.restic-backups-shade-to-dusk-maintenance.requires)
  ];
in
  assert lib.assertMsg (lib.all (value: value) invariants) "Host security/architecture invariant failed";
    pkgs.runCommand "configuration-invariants" {} "touch $out"
