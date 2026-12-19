{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  dedicated = inventory.backups.dedicatedShadeSftp;
  repository = "/persist/backups/restic/shade";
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
      after = ["agenix.service" "systemd-tmpfiles-resetup.service"];
      requires = ["agenix.service"];
      path = [pkgs.restic];
      environment = {
        RESTIC_REPOSITORY = repository;
        RESTIC_CACHE_DIR = "/var/cache/restic-shade-maintenance";
      };
      serviceConfig = {
        Type = "oneshot";
        User = "shade-backup";
        CacheDirectory = "restic-shade-maintenance";
        LoadCredential = "repository-password:${config.age.secrets.restic-shade-password.path}";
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
        "d /var/lib/prometheus-node-exporter-textfiles 0755 root root -"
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
