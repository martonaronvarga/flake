{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  cfg = config.local.backups.removable;
  quotedPaths = lib.concatMapStringsSep " " lib.escapeShellArg cfg.paths;
  backup = pkgs.writeShellApplication {
    name = "dusk-backup-external";
    runtimeInputs = with pkgs; [
      btrfs-progs
      coreutils
      cryptsetup
      findutils
      gnugrep
      mount
      restic
      systemd
      util-linux
    ];
    text = ''
      set -euo pipefail

      if [ "$(id -u)" -ne 0 ]; then
        exec sudo "$0" "$@"
      fi

      exec 9>/run/lock/dusk-backup-external.lock
      flock -n 9 || { echo "External backup is already running" >&2; exit 1; }
      if mountpoint -q ${lib.escapeShellArg cfg.mountPoint} ||
        cryptsetup status ${lib.escapeShellArg cfg.mapperName} >/dev/null 2>&1; then
        echo "Backup mount or mapper is already in use; refusing to take ownership" >&2
        exit 1
      fi

      device=${lib.escapeShellArg cfg.deviceById}
      mapper=/dev/mapper/${lib.escapeShellArg cfg.mapperName}
      actual_uuid="$(cryptsetup luksUUID "$device")"
      if [ "$actual_uuid" != ${lib.escapeShellArg cfg.luksUuid} ]; then
        echo "Refusing unexpected backup disk: LUKS UUID is $actual_uuid" >&2
        exit 1
      fi

      restore_forgejo=false
      cleanup() {
        status=$?
        trap - EXIT
        if [ "$restore_forgejo" = true ]; then
          systemctl start forgejo.service || status=1
        fi
        if mountpoint -q ${lib.escapeShellArg cfg.mountPoint}; then
          umount ${lib.escapeShellArg cfg.mountPoint} || status=1
        fi
        if cryptsetup status ${lib.escapeShellArg cfg.mapperName} >/dev/null 2>&1; then
          cryptsetup close ${lib.escapeShellArg cfg.mapperName} || status=1
        fi
        exit "$status"
      }
      trap cleanup EXIT
      trap 'exit 130' INT
      trap 'exit 143' TERM

      cryptsetup open "$device" ${lib.escapeShellArg cfg.mapperName}
      install -d -m 0700 ${lib.escapeShellArg cfg.mountPoint}
      mount -o subvolid=5,nodev,nosuid,noexec "$mapper" ${lib.escapeShellArg cfg.mountPoint}

      dusk_repo=${lib.escapeShellArg "${cfg.mountPoint}/dusk-restic/repository"}
      shade_mirror=${lib.escapeShellArg "${cfg.mountPoint}/shade-mirror"}
      for path in "$dusk_repo" "$shade_mirror"; do
        if [ ! -d "$path" ]; then
          echo "Missing provisioned backup path: $path" >&2
          exit 1
        fi
      done

      export RESTIC_PASSWORD_FILE=${lib.escapeShellArg cfg.passwordFile}
      export RESTIC_REPOSITORY="$dusk_repo"
      if [ ! -f "$dusk_repo/config" ]; then restic init; fi
      restic snapshots >/dev/null
      ${lib.optionalString config.services.forgejo.dump.enable ''
        # The complete Forgejo dump is the consistent recovery point. Leave it
        # in the backup directory before resuming the service and copying state.
        if systemctl is-active --quiet forgejo.service; then
          restore_forgejo=true
          systemctl stop forgejo.service
        fi
        systemctl restart forgejo-dump.service
        if [ "$restore_forgejo" = true ]; then
          systemctl start forgejo.service
          restore_forgejo=false
        fi
      ''}
      restic backup ${quotedPaths}
      restic forget --prune --keep-daily 7 --keep-weekly 8 --keep-monthly 12
      restic check --read-data-subset=1G

      export RESTIC_PASSWORD_FILE=${lib.escapeShellArg cfg.shadePasswordFile}
      export RESTIC_REPOSITORY="$shade_mirror"
      if [ ! -f "$shade_mirror/config" ]; then restic init; fi
      # Restic holds source/destination locks while copying; rsync cannot
      # protect against a concurrent source prune removing referenced packs.
      restic copy --from-repo ${lib.escapeShellArg cfg.shadeRepository} \
        --from-password-file ${lib.escapeShellArg cfg.shadePasswordFile}
      restic check --read-data-subset=1G

      btrfs scrub start -B ${lib.escapeShellArg cfg.mountPoint}
      umount ${lib.escapeShellArg cfg.mountPoint}
      cryptsetup close ${lib.escapeShellArg cfg.mapperName}
      install -d -m 0755 /var/lib/prometheus-node-exporter-textfiles
      printf 'dusk_external_backup_last_success_seconds %s\n' "$(date +%s)" \
        > /var/lib/prometheus-node-exporter-textfiles/external-backup.prom.tmp
      mv /var/lib/prometheus-node-exporter-textfiles/external-backup.prom.tmp \
        /var/lib/prometheus-node-exporter-textfiles/external-backup.prom
    '';
  };
in {
  options.local.backups.removable = {
    enable = lib.mkEnableOption "manual encrypted removable Restic backup";
    deviceById = lib.mkOption {
      type = lib.types.str;
      default = "";
    };
    luksUuid = lib.mkOption {
      type = lib.types.str;
      default = "";
    };
    mapperName = lib.mkOption {
      type = lib.types.str;
      default = "dusk-backup";
    };
    mountPoint = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/dusk-backup";
    };
    passwordFile = lib.mkOption {
      type = lib.types.str;
      default = "";
    };
    shadePasswordFile = lib.mkOption {
      type = lib.types.str;
      default = "";
    };
    shadeRepository = lib.mkOption {
      type = lib.types.str;
      default = "/persist/backups/restic/shade";
    };
    paths = lib.mkOption {
      type = lib.types.nonEmptyListOf lib.types.str;
      default =
        [
          "/persist/backups/continuwuity"
          "/persist/backups/forgejo"
          "/persist/backups/vaultwarden"
          "/persist/etc/agenix"
          "/var/lib/forgejo"
          "/var/lib/continuwuity"
          "/var/lib/vaultwarden"
          "/var/lib/radicle"
          "/var/lib/martonaronvarga"
        ]
        ++ lib.optionals inventory.matrixLab.enable [
          "/persist/backups/matrix"
          "/var/lib/matrix-synapse"
          "/var/lib/mautrix-slack"
          "/var/lib/draupnir"
        ];
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.hasPrefix "/dev/disk/by-id/" cfg.deviceById;
        message = "removable backup deviceById must use /dev/disk/by-id";
      }
      {
        assertion = cfg.luksUuid != "" && cfg.passwordFile != "" && cfg.shadePasswordFile != "";
        message = "removable backup requires LUKS UUID and both Restic password files";
      }
    ];
    environment.systemPackages = [backup];
  };
}
