{
  config,
  lib,
  ...
}: let
  cfg = config.local.backups.resticSftp;
  timerType = lib.types.submodule ({config, ...}: {
    options = {
      OnActiveSec = lib.mkOption {
        type = lib.types.nullOr lib.types.nonEmptyStr;
        default = null;
      };
      OnCalendar = lib.mkOption {
        type = lib.types.nullOr lib.types.nonEmptyStr;
        default =
          if config.OnActiveSec == null
          then "05:30"
          else null;
        defaultText = "05:30 unless OnActiveSec is set";
      };
      Persistent = lib.mkOption {
        type = lib.types.bool;
        default = config.OnCalendar != null;
        defaultText = lib.literalExpression "config.OnCalendar != null";
      };
      RandomizedDelaySec = lib.mkOption {
        type = lib.types.nonEmptyStr;
        default = "1h";
      };
    };
  });

  repositoryType = lib.types.submodule {
    options = {
      user = lib.mkOption {
        type = lib.types.nonEmptyStr;
        default = "root";
        description = "Local user that runs the backup.";
      };

      target = {
        user = lib.mkOption {
          type = lib.types.nonEmptyStr;
          description = "Remote SSH user for the backup target.";
        };

        host = lib.mkOption {
          type = lib.types.nonEmptyStr;
          description = "Remote SSH host for the backup target.";
        };

        repositoryPath = lib.mkOption {
          type = lib.types.nonEmptyStr;
          description = "Remote path of the Restic repository.";
        };

        hostKey = lib.mkOption {
          type = lib.types.nonEmptyStr;
          description = "Pinned OpenSSH known_hosts line for the remote target.";
        };
      };

      identityFile = lib.mkOption {
        type = lib.types.externalPath;
        description = "SSH private key used for the backup target.";
      };

      passwordFile = lib.mkOption {
        type = lib.types.externalPath;
        description = "Restic repository password file.";
      };

      inhibitSleep = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to block system sleep for the complete backup job.";
      };
    };
  };

  jobType = lib.types.submodule {
    options = {
      enable = lib.mkEnableOption "this Restic SFTP job";
      repository = lib.mkOption {
        type = lib.types.enum (lib.attrNames cfg.repositories);
        description = "Configured SFTP repository for this job.";
      };
      paths = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Paths included in the backup.";
      };

      exclude = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Restic exclude patterns.";
      };

      pruneOpts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "--keep-daily 14"
          "--keep-weekly 8"
          "--keep-monthly 12"
        ];
        description = "Restic retention options.";
      };

      checkOpts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = ["--read-data-subset=1G"];
        description = "Restic check options.";
      };

      extraBackupArgs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Additional arguments for the Restic backup command.";
      };

      prepareUnits = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Best-effort preparation units to finish before inhibiting sleep.";
      };

      timerConfig = lib.mkOption {
        type = timerType;
        default = {};
        description = "Systemd timer configuration for the backup job.";
      };
    };
  };
in {
  options.local.backups.resticSftp = {
    repositories = lib.mkOption {
      type = lib.types.attrsOf repositoryType;
      default = {};
      description = "Shared Restic transport, credentials and execution policy. The name identifies the pinned host file.";
    };
    jobs = lib.mkOption {
      type = lib.types.attrsOf jobType;
      default = {};
      description = "Restic backup jobs that use SFTP repositories with pinned SSH host keys.";
    };
  };
}
