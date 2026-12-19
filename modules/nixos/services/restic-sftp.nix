{
  config,
  lib,
  pkgs,
  ...
}: let
  jobType = lib.types.submodule ({name, ...}: {
    options = {
      enable = lib.mkEnableOption "this Restic SFTP backup job";

      user = lib.mkOption {
        type = lib.types.str;
        default = "root";
        description = "Local user that runs the backup.";
      };

      target = {
        user = lib.mkOption {
          type = lib.types.str;
          description = "Remote SSH user for the backup target.";
        };

        host = lib.mkOption {
          type = lib.types.str;
          description = "Remote SSH host for the backup target.";
        };

        repositoryPath = lib.mkOption {
          type = lib.types.str;
          description = "Remote path of the Restic repository.";
        };

        hostKey = lib.mkOption {
          type = lib.types.str;
          description = "Pinned OpenSSH known_hosts line for the remote target.";
        };

        knownHostsName = lib.mkOption {
          type = lib.types.str;
          default = name;
          description = "Name of the generated known_hosts.d file.";
        };
      };

      identityFile = lib.mkOption {
        type = lib.types.str;
        description = "SSH private key used for the backup target.";
      };

      passwordFile = lib.mkOption {
        type = lib.types.path;
        description = "Restic repository password file.";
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

      serviceConfig = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = {};
        description = "Additional systemd resource controls for this backup job.";
      };

      inhibitSleep = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to block system sleep for the complete backup job.";
      };

      timerConfig = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = {
          OnCalendar = "05:30";
          RandomizedDelaySec = "1h";
          Persistent = true;
        };
        description = "Systemd timer configuration for the backup job.";
      };
    };
  });

  cfg = config.local.backups.resticSftp;
  enabledJobs = lib.filterAttrs (_: job: job.enable) cfg.jobs;
  repositoryLock = job: "/run/restic-sftp-locks/${builtins.hashString "sha256" "${job.target.host}:${job.target.repositoryPath}"}.lock";
in {
  options.local.backups = {
    resticSftp.jobs = lib.mkOption {
      type = lib.types.attrsOf jobType;
      default = {};
      description = "Restic backup jobs that use SFTP repositories with pinned SSH host keys.";
    };
  };

  config = lib.mkIf (enabledJobs != {}) {
    environment.systemPackages = [pkgs.restic];

    systemd.tmpfiles.rules =
      ["d /run/restic-sftp-locks 0755 root root -"]
      ++ lib.unique (lib.mapAttrsToList (_: job: "f ${repositoryLock job} 0600 ${job.user} - -") enabledJobs);

    environment.etc = lib.mapAttrs' (_: job:
      lib.nameValuePair "ssh/known_hosts.d/${job.target.knownHostsName}" {
        text = ''
          ${job.target.hostKey}
        '';
      })
    enabledJobs;

    services.restic.backups =
      lib.mapAttrs (_: job: let
        sftpCommand = "ssh ${job.target.user}@${job.target.host} -i ${job.identityFile} -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o ControlMaster=no -o ControlPath=none -o ControlPersist=no -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/ssh/known_hosts.d/${job.target.knownHostsName} -s sftp";
        sftpOption = "sftp.command=${sftpCommand}";
      in {
        inherit (job) user paths exclude passwordFile timerConfig;
        extraBackupArgs = job.extraBackupArgs ++ ["--retry-lock=1h"];
        pruneOpts = job.pruneOpts ++ lib.optional (job.pruneOpts != []) "--retry-lock=1h";
        checkOpts = job.checkOpts ++ lib.optional (job.checkOpts != []) "--retry-lock=1h";
        initialize = true;
        repository = "sftp:${job.target.user}@${job.target.host}:${job.target.repositoryPath}";
        extraOptions = [
          "sftp.command='${sftpCommand}'"
        ];
        backupPrepareCommand = ''
          ${pkgs.restic}/bin/restic -o ${lib.escapeShellArg sftpOption} unlock
        '';
      })
      enabledJobs;

    systemd.services = lib.mkMerge (lib.mapAttrsToList (name: job: let
      sleepInhibitor = pkgs.writeShellApplication {
        name = "restic-${name}-sleep-inhibitor";
        runtimeInputs = [pkgs.coreutils pkgs.systemd];
        text = ''
          child_pid=""

          cleanup() {
            if [[ -n "$child_pid" ]]; then
              kill "$child_pid" 2>/dev/null || true
              wait "$child_pid" 2>/dev/null || true
            fi
          }

          terminate() {
            cleanup
            trap - EXIT
            exit 0
          }

          trap cleanup EXIT
          trap terminate INT TERM

          while true; do
            systemd-inhibit \
              --what=sleep \
              --who=${lib.escapeShellArg "Restic backup ${name}"} \
              --why=${lib.escapeShellArg "Protecting an active Restic SFTP backup"} \
              --mode=block \
              sleep infinity &
            child_pid=$!

            # A persistent timer can fire while the machine is still resuming.
            # systemd-inhibit exits immediately in that case, so wait briefly
            # and retry instead of leaving a failed helper unit behind.
            sleep 1
            if kill -0 "$child_pid" 2>/dev/null; then
              systemd-notify --ready
              wait "$child_pid"
              exit $?
            fi

            wait "$child_pid" 2>/dev/null || true
            child_pid=""
            sleep 1
          done
        '';
      };
    in
      {
        "restic-backups-${name}-repository-lock" = {
          description = "Serialize Restic jobs accessing ${job.target.host}:${job.target.repositoryPath}";
          unitConfig.StopWhenUnneeded = true;
          serviceConfig = {
            Type = "notify";
            NotifyAccess = "all";
            User = job.user;
            TimeoutStartSec = "2h";
            ExecStart = pkgs.writeShellScript "restic-${name}-repository-lock" ''
              exec 9>${lib.escapeShellArg (repositoryLock job)}
              ${pkgs.util-linux}/bin/flock --exclusive 9
              ${pkgs.systemd}/bin/systemd-notify --ready
              exec ${pkgs.coreutils}/bin/sleep infinity
            '';
          };
        };
        "restic-backups-${name}" =
          {
            after = ["restic-backups-${name}-repository-lock.service"];
            requires = ["restic-backups-${name}-repository-lock.service"];
            startLimitIntervalSec = 7200;
            startLimitBurst = 4;
            serviceConfig =
              {
                Restart = "on-failure";
                RestartSec = "15m";
                KillMode = "control-group";
              }
              // job.serviceConfig;
          }
          // lib.optionalAttrs job.inhibitSleep {
            after = ["restic-backups-${name}-repository-lock.service" "restic-backups-${name}-sleep-inhibitor.service"];
            requires = ["restic-backups-${name}-repository-lock.service" "restic-backups-${name}-sleep-inhibitor.service"];
          };
      }
      // lib.optionalAttrs job.inhibitSleep {
        "restic-backups-${name}-sleep-inhibitor" = {
          description = "Sleep inhibitor for Restic backup ${name}";
          unitConfig.StopWhenUnneeded = true;
          serviceConfig = {
            Type = "notify";
            ExecStart = lib.getExe sleepInhibitor;
            TimeoutStartSec = "infinity";
          };
        };
      })
    enabledJobs);
  };
}
