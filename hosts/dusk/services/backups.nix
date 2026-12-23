{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  dedicated = inventory.backups.dedicatedShadeSftp;
  repository = config.local.backups.removable.shadeRepository;
  metrics = "/var/lib/prometheus-node-exporter-textfiles";
  password = "repository-password:${config.age.secrets.restic-shade-password.path}";
in {
  environment.systemPackages = with pkgs; [restic];

  users.groups.shade-backup = lib.mkIf dedicated {};
  users.users.shade-backup = lib.mkIf dedicated {
    isSystemUser = true;
    group = "shade-backup";
    shell = pkgs.bashInteractive;
    openssh.authorizedKeys.keys = [
      ''restrict,from="${inventory.network.shade.wireguard.address}" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOy5xCpwgVjG68vGrdk6vsoy5r2qkcI1EnbQOnVbys2r shade-to-dusk-restic''
    ];
  };

  services.openssh.settings.AllowUsers = lib.optional dedicated "shade-backup";
  services.openssh.extraConfig = lib.mkIf dedicated ''
    Match User shade-backup
      ChrootDirectory /persist/backups/restic
      ForceCommand internal-sftp -d /shade
      DisableForwarding yes
      PermitTTY no
    Match All
  '';

  systemd = {
    services.restic-backups-shade-local-maintenance = lib.mkIf dedicated {
      description = "Check and prune the Shade backup repository locally";
      after = ["systemd-tmpfiles-setup.service"];
      unitConfig.RequiresMountsFor = repository;
      path = [pkgs.restic];
      environment = {
        RESTIC_REPOSITORY = repository;
        RESTIC_CACHE_DIR = "/var/cache/restic-shade-maintenance";
      };
      serviceConfig = {
        Type = "oneshot";
        User = "shade-backup";
        CacheDirectory = "restic-shade-maintenance";
        LoadCredential = password;
        ProtectSystem = "strict";
        ReadWritePaths = [repository];
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
      script = ''
        export RESTIC_PASSWORD_FILE="$CREDENTIALS_DIRECTORY/repository-password"
        restic forget --prune --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --retry-lock=1h
        restic check --read-data-subset=1G --retry-lock=1h
      '';
    };

    # Read the receiving repository even when the laptop is offline. Local
    # archives and the Vaultwarden stamp are published only after success.
    services.backup-freshness = {
      description = "Publish backup completion times for node-exporter";
      unitConfig.RequiresMountsFor = [repository metrics];
      path = with pkgs; [coreutils findutils jq restic];
      serviceConfig = {
        Type = "oneshot";
        LoadCredential = password;
        ProtectSystem = "strict";
        ReadWritePaths = [metrics];
        PrivateTmp = true;
        PrivateNetwork = true;
        ProtectHome = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = ["CAP_DAC_READ_SEARCH"];
        TimeoutStartSec = "5min";
        Nice = 15;
        IOSchedulingClass = "idle";
      };
      script = ''
        export RESTIC_PASSWORD_FILE="$CREDENTIALS_DIRECTORY/repository-password"
        export RESTIC_REPOSITORY=${lib.escapeShellArg repository}
        exec ${pkgs.bash}/bin/bash ${./backup-freshness.sh} \
          ${lib.escapeShellArg config.services.forgejo.dump.backupDir} \
          ${lib.escapeShellArg config.services.vaultwarden.backupDir} ${metrics}
      '';
    };
    timers.backup-freshness = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitInactiveSec = "15min";
      };
    };

    timers.restic-backups-shade-local-maintenance = lib.mkIf dedicated {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "Sun 04:30";
        RandomizedDelaySec = "1h";
        Persistent = true;
      };
    };

    tmpfiles.rules =
      [
        "d /persist/backups 0755 root root -"
        "d /persist/backups/continuwuity 0750 root continuwuity -"
        "d /persist/backups/continuwuity/database 0750 continuwuity continuwuity -"
        "d /persist/backups/continuwuity/weekly 0750 root root -"
        "d /persist/backups/restic/offsite 0750 root root -"
        "d ${metrics} 0755 root root -"
      ]
      ++ (
        if dedicated
        then [
          "d /persist/backups/restic 0755 root root -"
          "d ${repository} 0750 shade-backup shade-backup -"
          "Z ${repository} - shade-backup shade-backup -"
        ]
        else [
          "d /persist/backups/restic 0750 usu users -"
          "d ${repository} 0750 usu users -"
          "Z ${repository} - usu users -"
        ]
      )
      ++ lib.optional inventory.matrixLab.enable "d /persist/backups/matrix 0750 postgres postgres -";
  };
}
