{
  self,
  lib,
}: let
  inventory = lib.recursiveUpdate (import ../parts/inventory.nix) {
    backups.dedicatedShadeSftp = true;
    rfcs.enable = false;
    radicle.enable = false;
    network.wireguard.interface = "wg-test";
  };
  policy = import ../lib/gloamFirewall.nix inventory;
  withLab = import ../lib/gloamFirewall.nix (lib.recursiveUpdate inventory {matrixLab.enable = true;});
  variant = name: modules:
    (self.nixosConfigurations.${name}.extendModules {
      inherit modules;
      specialArgs = {inherit inventory;};
    }).config;
  repository = {
    passwordFile = "/run/fixture-password";
    identityFile = "/run/fixture-key";
    target = {
      user = "test";
      host = "localhost";
      repositoryPath = "/test";
      hostKey = "fixture";
    };
  };
  # Evaluate invalid input separately so a failure in a full host cannot
  # accidentally satisfy these tests.
  invalid =
    (lib.evalModules {
      specialArgs.pkgs = self.nixosConfigurations.dusk.pkgs;
      modules = [
        ../modules/nixos/services/restic-sftp.nix
        {
          options.assertions = lib.mkOption {type = lib.types.listOf lib.types.raw;};
          config = {
            # Only the backup options and assertions are under test here.
            _module.check = false;
            local.backups.resticSftp = {
              repositories.fixture = repository // {passwordFile = builtins.toFile "invalid-password" "fixture";};
              jobs.broken = {
                enable = true;
                repository = "fixture";
                timerConfig.OnCalendar = null;
                pruneOpts = [];
                checkOpts = [];
              };
            };
          };
        }
      ];
    }).config;
  shade = variant "shade" [
    {
      home-manager.users.usu.accounts.email.accounts = {
        personal.automaticSync = false;
        work.automaticSync = true;
      };
    }
  ];
  home = shade.home-manager.users.usu;
  dusk = variant "dusk" [
    {
      local.rootlessCi = {
        uid = 1986;
        home = "/var/lib/ci-fixture";
      };
      local.backups.resticSftp = {
        repositories.fixture = repository;
        jobs = lib.genAttrs ["calendar" "relative"] (name: {
          enable = true;
          repository = "fixture";
          paths = ["/example"];
          timerConfig =
            if name == "calendar"
            then {RandomizedDelaySec = "2h";}
            else {OnActiveSec = "1d";};
        });
      };
    }
  ];
  gloam = variant "gloam" [];
  runner = dusk.systemd.services.gitea-runner-dusk;
  maintenance = dusk.systemd.services.restic-backups-shade-local-maintenance;
  calendar = dusk.systemd.timers.restic-backups-calendar.timerConfig;
  relative = dusk.systemd.timers.restic-backups-relative.timerConfig;
  inherit (inventory.network.wireguard) interface;
in {
  reject-store-credentials = !(builtins.tryEval invalid.local.backups.resticSftp.repositories.fixture.passwordFile).success;
  reject-empty-job-and-timer = lib.count (a: !a.assertion) invalid.assertions == 2;
  dedicated-backups =
    lib.elem "shade-backup" dusk.services.openssh.settings.AllowUsers
    && maintenance.serviceConfig.LoadCredential == "repository-password:${dusk.age.secrets.restic-shade-password.path}"
    && lib.all (unit: builtins.hasAttr unit dusk.systemd.units) maintenance.requires
    && dusk.systemd.timers.restic-backups-shade-local-maintenance.wantedBy == ["timers.target"]
    && !(shade.services.restic.backups ? shade-to-dusk-maintenance)
    && shade.local.backups.resticSftp.repositories.dusk-restic.identityFile == shade.age.secrets.shade-dusk-restic-key.path;
  mail-policy =
    home.accounts.email.accounts.work.imapnotify.enable
    && !home.accounts.email.accounts.personal.imapnotify.enable
    && home.programs.aerc.extraAccounts.personal.check-mail == "0s"
    && home.programs.aerc.extraAccounts.work.check-mail == "5m"
    && home.systemd.user.timers.mail-sync-work-fast.Install.WantedBy == ["timers.target"]
    && home.systemd.user.timers.ttk-mail-check.Install.WantedBy == ["timers.target"]
    && home.systemd.user.timers.mail-sync-personal-slow.Install.WantedBy == []
    && home.systemd.user.timers.aerc-oauth-check.Install.WantedBy == [];
  rfcs-disabled =
    !(dusk.services.nginx.virtualHosts ? ${inventory.rfcs.domain})
    && !(gloam.services.nginx.virtualHosts ? ${inventory.rfcs.domain})
    && !lib.elem inventory.network.dusk.ports.rfcs dusk.networking.firewall.interfaces.${interface}.allowedTCPPorts;
  jitter-preserves-trigger = calendar.OnCalendar == "05:30" && calendar.Persistent && calendar.RandomizedDelaySec == "2h";
  relative-timer = relative.OnActiveSec == "1d" && !(relative ? OnCalendar) && !relative.Persistent;
  runner-identity =
    runner.bindsTo
    == ["user@1986.service"]
    && runner.environment.DOCKER_HOST == "unix:///run/user/1986/podman/podman.sock"
    && runner.serviceConfig.WorkingDirectory == "/var/lib/ci-fixture";
  forwarding-policy =
    lib.splitString "\n" gloam.networking.firewall.extraForwardRules
    == policy.forwardRules
    && policy.toDusk == lib.sort builtins.lessThan (lib.unique dusk.networking.firewall.interfaces.${interface}.allowedTCPPorts)
    && policy.toShade == lib.sort builtins.lessThan (lib.unique shade.networking.firewall.interfaces.${interface}.allowedTCPPorts)
    && !(lib.elem inventory.network.dusk.ports.matrixLab policy.toDusk)
    && withLab.toDusk == lib.sort builtins.lessThan (policy.toDusk ++ [inventory.network.dusk.ports.matrixLab])
    && withLab.toShade == policy.toShade;
  renamed-tunnel =
    dusk.networking.wg-quick.interfaces ? ${interface}
    && lib.elem 22 dusk.networking.firewall.interfaces.${interface}.allowedTCPPorts
    && lib.elem 22 gloam.networking.firewall.interfaces.${interface}.allowedTCPPorts;
  seed-disabled =
    !(home.systemd.user.services ? radicle-node)
    && !(shade.age.secrets ? radicle-user-passphrase)
    && !dusk.services.radicle.enable
    && !(dusk.age.secrets ? radicle-seed-key)
    && !lib.elem "/var/lib/radicle" dusk.local.backups.removable.paths
    && !lib.elem inventory.network.dusk.ports.radicleNode gloam.networking.firewall.allowedTCPPorts
    && !(gloam.systemd.sockets ? radicle-proxy);
}
