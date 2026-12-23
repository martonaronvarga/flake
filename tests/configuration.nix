{
  self,
  lib,
  pkgs,
}: let
  dusk = self.nixosConfigurations.dusk.config;
  gloam = self.nixosConfigurations.gloam.config;
  shade = self.nixosConfigurations.shade.config;
  home = shade.home-manager.users.usu;
  inventory = import ../parts/inventory.nix;
  inherit (inventory.network.wireguard) interface;
  policy = import ../lib/gloamFirewall.nix inventory;
  peerPorts = host: lib.sort builtins.lessThan (lib.unique host.networking.firewall.interfaces.${interface}.allowedTCPPorts);
  invariants =
    (import ./variants.nix {inherit self lib;})
    // {
      root-rollback = lib.all (host: let
        unit = host.boot.initrd.systemd.services.btrfs-rollback;
      in
        unit.script
        == "volume=root\n" + builtins.readFile ../modules/nixos/scripts/rollback-subvolume.sh
        && lib.elem "sysroot.mount" unit.before
        && lib.elem "cryptsetup.target" unit.after
        && lib.elem "initrd.target" unit.wantedBy) [shade dusk gloam];
      gloam-cryptroot = lib.elem "systemd-cryptsetup@cryptroot.service" gloam.boot.initrd.systemd.services.btrfs-rollback.requires;
      dusk-mdns = lib.elem 5353 dusk.networking.firewall.allowedUDPPorts;
      dusk-ssh-users =
        lib.sort builtins.lessThan dusk.services.openssh.settings.AllowUsers
        == ["nix-builder"] ++ lib.optional (import ../parts/inventory.nix).backups.dedicatedShadeSftp "shade-backup" ++ ["usu"];
      dusk-ssh-private = !lib.elem 22 dusk.networking.firewall.allowedTCPPorts;
      dusk-ssh-no-global-rule = !dusk.services.openssh.openFirewall;
      dusk-ssh-wg = lib.elem 22 dusk.networking.firewall.interfaces.${interface}.allowedTCPPorts;
      deployment-members = builtins.attrNames self.colmenaHive.nodes == ["dusk"];
      deployment-systems = lib.all (name:
        self.colmenaHive.nodes.${name}.config.system.build.toplevel.drvPath
        == self.nixosConfigurations.${name}.config.system.build.toplevel.drvPath)
      (lib.attrNames self.colmenaHive.nodes);
      dusk-i2pd-static = !dusk.systemd.services.i2pd.serviceConfig.DynamicUser;
      dusk-i2pd-ids = dusk.users.users.i2pd.uid == 150 && dusk.users.groups.i2pd.gid == 150;
      dusk-wg-firewall = !lib.elem interface dusk.networking.firewall.trustedInterfaces;
      gloam-forwards =
        gloam.networking.firewall.filterForward
        && lib.splitString "\n" gloam.networking.firewall.extraForwardRules == policy.forwardRules
        && policy.toDusk == peerPorts dusk
        && policy.toShade == peerPorts shade;
      gloam-ssh-private = !lib.elem 22 gloam.networking.firewall.allowedTCPPorts;
      gloam-ssh-wg = lib.elem 22 gloam.networking.firewall.interfaces.${interface}.allowedTCPPorts;
      dusk-podman-rootless = !dusk.systemd.sockets.podman.enable && !dusk.systemd.services.podman.enable;
      dusk-runner-groups = !lib.elem "podman" dusk.users.users.${dusk.local.rootlessCi.user}.extraGroups;
      ci-egress = dusk.networking.nftables.tables.ci-egress.enable;
      gloam-luks-root = gloam.disko.devices.disk.main.content.partitions.root.content.type == "luks";
      gloam-luks-swap = gloam.disko.devices.disk.main.content.partitions.swap.content.type == "luks";
      hyprland-quiet = home.wayland.windowManager.hyprland.settings.config.debug.disable_logs;
      hyprland-owner = home.wayland.windowManager.hyprland.package == null;
      portal-owner = home.wayland.windowManager.hyprland.portalPackage == null;
      ttk-password-path = shade.age.secrets.ttk-mail-password.path == "/run/agenix/ttk-mail-password";
      ttk-password-owner = shade.age.secrets.ttk-mail-password.owner == "usu";
      ttk-password-mode = shade.age.secrets.ttk-mail-password.mode == "0400";
      website-backup = lib.elem "/var/lib/martonaronvarga" dusk.local.backups.removable.paths;
      cache-subvolume = builtins.hasAttr "/persist/cache" shade.disko.devices.disk.nvme.content.partitions.root.content.content.subvolumes;
      cache-home = home.xdg.cacheHome == "/persist/cache/usu/xdg";
      cache-ac-only = shade.systemd.services.shade-cache-clean.unitConfig.ConditionACPower;
      preserve-research = !(lib.elem "**/target" shade.services.restic.backups.shade-to-dusk.exclude);
      exclude-downloads = lib.elem "/persist/home/usu/downloads" shade.local.backups.resticSftp.jobs.shade-to-dusk.exclude;
      shade-mtu = shade.networking.wg-quick.interfaces.${interface}.mtu == 1360;
      dusk-auto-mtu = dusk.networking.wg-quick.interfaces.${interface}.mtu == null;
      exclude-models = lib.elem "/persist/home/usu/documents/backup/llm-downloads" shade.local.backups.resticSftp.jobs.shade-to-dusk.exclude;
      forgejo-dump-wrapper = lib.hasSuffix "/bin/dump-forgejo" dusk.systemd.services.forgejo-dump.serviceConfig.ExecStart;
      forgejo-no-privileged-prestart = lib.all (arg: !lib.hasPrefix "+" arg) dusk.systemd.services.forgejo.serviceConfig.ExecStartPre;
      forgejo-retention = dusk.services.forgejo.dump.age == "7d";
      home-rollback =
        lib.elem "shade.rollback_home=1" shade.boot.kernelParams
        && lib.hasSuffix (builtins.readFile ../modules/nixos/scripts/rollback-subvolume.sh) shade.boot.initrd.systemd.services.btrfs-home-rollback.script;
      persisted-timers = lib.any (d: d.directory == "/var/lib/systemd/timers") shade.environment.persistence."/persist".directories;
      persisted-tools = lib.all (dir: lib.any (d: d.directory == dir && d.mode == "0700") home.home.persistence."/persist".directories) [".agents" ".codex" ".local/share/licensed-fonts"];
      respect-sleep-inhibition = !shade.services.logind.settings.Login.LidSwitchIgnoreInhibited;
      login-no-fingerprint = !shade.security.pam.services.login.fprintAuth;
      polkit-no-fingerprint = !shade.security.pam.services."polkit-1".fprintAuth;
      lock-readiness = home.systemd.user.services.hyprlock-session.Service.Type == "notify";
      lock-before-suspend = lib.all (name:
        shade.systemd.services.${name}.overrideStrategy
        == "asDropin"
        && lib.hasSuffix "/shade-lock-before-sleep" shade.systemd.services.${name}.serviceConfig.ExecStartPre) [
        "systemd-suspend"
        "systemd-hibernate"
        "systemd-hybrid-sleep"
        "systemd-suspend-then-hibernate"
      ];
      scrub-inhibitor = lib.elem "btrfs-scrub-sleep-inhibitor@%i.service" shade.systemd.services."btrfs-scrub@".requires;
      exporter-apparmor = shade.systemd.services.prometheus-node-exporter.serviceConfig.AppArmorProfile == "node-exporter";
      dusk-exporter-enforced = dusk.security.apparmor.policies.node-exporter.state == "enforce";
      restic-arguments = lib.all (arg: lib.elem arg shade.services.restic.backups.shade-to-dusk.extraBackupArgs) ["--no-scan" "--read-concurrency=1"];
      shared-maintenance-limits = let
        limits = shade.systemd.slices.maintenance.sliceConfig;
      in
        limits.MemoryHigh
        == "1G"
        && limits.IOReadIOPSMax == "/dev/nvme0n1 120"
        && shade.systemd.services.shade-cache-clean.serviceConfig.Slice == "maintenance.slice";
      restic-limits = lib.all (name: let
        unit = shade.systemd.services."restic-backups-${name}";
      in
        unit.serviceConfig.Slice
        == "maintenance.slice"
        && lib.elem "shade-backup-drain.service" unit.after
        && lib.elem "shade-backup-drain.service" unit.wants)
      (lib.attrNames shade.services.restic.backups);
      restic-init =
        shade.services.restic.backups.shade-to-dusk.initialize
        && (shade.services.restic.backups ? shade-to-dusk-maintenance -> !shade.services.restic.backups.shade-to-dusk-maintenance.initialize);
      restic-retry = lib.elem "--retry-lock=1h" shade.services.restic.backups.shade-to-dusk.extraBackupArgs;
      restic-lock = lib.elem "restic-backups-shade-to-dusk-repository-lock.service" shade.systemd.services.restic-backups-shade-to-dusk.requires;
      maintenance-lock =
        shade.local.backups.resticSftp.jobs.shade-to-dusk-maintenance.enable
        -> lib.elem "restic-backups-shade-to-dusk-maintenance-repository-lock.service" shade.systemd.services.restic-backups-shade-to-dusk-maintenance.requires;
      paused-work-polling =
        home.systemd.user.timers.mail-sync-work-fast.Install.WantedBy
        == []
        && lib.hasSuffix "/bin/false" home.systemd.user.services.mail-sync-work-fast.Service.ExecCondition
        && !home.accounts.email.accounts.work.imapnotify.enable
        && home.systemd.user.timers.ttk-mail-check.Install.WantedBy == []
        && home.programs.aerc.extraAccounts.work.check-mail == "0s"
        && home.accounts.email.accounts.personal.imapnotify.enable;
      mail-channels =
        home.accounts.email.accounts.personal.mbsync.groups.personal-slow.channels.trash.farPattern
        == "[Gmail]/Bin"
        && home.accounts.email.accounts.work.mbsync.groups.work-slow.channels.junk.nearPattern == "Junk";
      restic-inhibitor-order = lib.all (name: let
        unit = shade.systemd.services."restic-backups-${name}-sleep-inhibitor";
      in
        unit.serviceConfig.TimeoutStartSec
        == "20s"
        && lib.all (dep: lib.elem dep unit.after)
        (["restic-backups-${name}-repository-lock.service"] ++ shade.local.backups.resticSftp.jobs.${name}.prepareUnits))
      (lib.attrNames shade.services.restic.backups);
    };
  failures = lib.attrNames (lib.filterAttrs (_: valid: !valid) invariants);
in
  assert lib.assertMsg (failures == []) "Failed invariants: ${lib.concatStringsSep ", " failures}";
    pkgs.runCommand "configuration-invariants" {} "touch $out"
