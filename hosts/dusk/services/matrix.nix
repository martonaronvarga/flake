{
  inventory,
  lib,
  pkgs,
  ...
}: let
  inherit (inventory) domain network;
  backupRoot = "/persist/backups/continuwuity";
  databaseBackup = "${backupRoot}/database";
  weeklyBackup = "${backupRoot}/weekly";
  metricsDir = "/var/lib/prometheus-node-exporter-textfiles";
  maintenance = pkgs.writeShellApplication {
    name = "continuwuity-maintenance";
    runtimeInputs = with pkgs; [coreutils findutils gnugrep systemd];
    text = ''
      set -euo pipefail

      started="$(date +%s.%N)"
      systemctl kill --signal=SIGUSR2 continuwuity.service

      deadline=$((''${started%%.*} + 600))
      completion='^Done\. Currently have [1-9][0-9]* backups\.$'
      while true; do
        if journalctl --unit=continuwuity.service --since "@$started" --output cat --no-pager | grep -Ex "$completion" >/dev/null &&
          find ${databaseBackup} -type f -newermt "@$started" -print -quit | grep -q .; then
          break
        fi
        if [ "$(date +%s)" -ge "$deadline" ]; then
          echo "Continuwuity did not report completion of a fresh database backup within 10 minutes." >&2
          exit 1
        fi
        sleep 5
      done

      install -d -m 0755 ${metricsDir}
      metric_tmp=${metricsDir}/continuwuity-maintenance.prom.tmp
      printf 'continuwuity_backup_last_success_seconds %s\n' "$(date +%s)" > "$metric_tmp"
      mv "$metric_tmp" ${metricsDir}/continuwuity-maintenance.prom
    '';
  };
  weeklyArchive = pkgs.writeShellApplication {
    name = "continuwuity-weekly-archive";
    runtimeInputs = with pkgs; [coreutils gnutar zstd];
    text = ''
      set -euo pipefail
      umask 077
      root="''${1:-/}"
      root="''${root%/}"
      weekly="$root${weeklyBackup}"
      metrics="$root${metricsDir}"

      stamp="$(date --utc +%Y%m%dT%H%M%S%NZ)"
      archive="$weekly/continuwuity-$stamp.tar.zst"
      staged="$(mktemp "$weekly/.continuwuity-XXXXXXXX")"
      trap 'if [[ -e "$staged" ]]; then unlink "$staged"; fi' EXIT
      tar --zstd -C "''${root:-/}" -cpf "$staged" \
        persist/backups/continuwuity/database \
        var/lib/continuwuity/media
      tar --zstd -tf "$staged" >/dev/null
      mv -T -- "$staged" "$archive"
      touch "$archive.verified"

      # Only verified archives count toward retention, including older archives
      # created before verification was introduced.
      count=0
      shopt -s nullglob
      archives=("$weekly"/continuwuity-*.tar.zst)
      for ((index = ''${#archives[@]} - 1; index >= 0; index--)); do
        archive="''${archives[index]}"
        marker="$archive.verified"
        if [[ ! -f "$marker" || "$archive" -nt "$marker" ]]; then
          if ! tar --zstd -tf "$archive" >/dev/null; then
            echo "Ignoring invalid archive: $archive" >&2
            continue
          fi
          touch "$marker"
        fi
        if (( count < 4 )); then
          count=$((count + 1))
        else
          unlink "$archive"
          unlink "$marker"
        fi
      done

      metric_tmp="$metrics/continuwuity-weekly.prom.tmp"
      printf 'continuwuity_weekly_archive_last_success_seconds %s\n' "$(date +%s)" > "$metric_tmp"
      printf 'continuwuity_weekly_archive_count %s\n' "$count" >> "$metric_tmp"
      # Only the metrics need to be readable by node-exporter under umask 077.
      chmod 0644 "$metric_tmp"
      mv "$metric_tmp" "$metrics/continuwuity-weekly.prom"
    '';
  };
in {
  services.matrix-continuwuity = {
    enable = true;
    settings.global = {
      server_name = domain;
      address = [network.dusk.wireguard.address];
      port = [network.dusk.ports.matrix];
      max_request_size = 50 * 1024 * 1024;
      new_user_displayname_suffix = "";

      allow_registration = false;
      allow_guest_registration = false;
      allow_encryption = true;
      allow_federation = true;
      trusted_servers = ["matrix.org"];
      allow_public_room_directory_over_federation = false;
      lockdown_public_room_directory = true;
      allow_web_indexing = false;
      allow_device_name_federation = false;
      allow_inbound_profile_lookup_federation_requests = true;
      allow_local_presence = true;
      allow_incoming_presence = true;
      allow_outgoing_presence = false;

      url_preview_domain_contains_allowlist = [];
      url_preview_domain_explicit_allowlist = [];
      url_preview_url_contains_allowlist = [];

      allow_announcements_check = false;
      log = "warn";
      admins_list = ["@usu:${domain}"];
      database_backup_path = databaseBackup;
      database_backups_to_keep = 7;
      admin_signal_execute = [
        "server backup-database"
        "media delete-past-remote-media -b 90d"
      ];
      well_known = {
        client = "https://matrix.${domain}";
        server = "matrix.${domain}:443";
        support_role = "m.role.admin";
        support_mxid = "@usu:${domain}";
      };
    };
  };

  networking.firewall.interfaces.${network.wireguard.interface}.allowedTCPPorts = [
    network.dusk.ports.matrix
  ];

  systemd.services = {
    continuwuity = {
      after = ["wg-quick-${network.wireguard.interface}.service"];
      requires = ["wg-quick-${network.wireguard.interface}.service"];
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        ReadWritePaths = [databaseBackup];
      };
    };
    continuwuity-maintenance = {
      description = "Create a Continuwuity backup and prune old remote media";
      after = ["continuwuity.service"];
      requires = ["continuwuity.service"];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${maintenance}/bin/continuwuity-maintenance";
      };
    };
    continuwuity-weekly-archive = {
      description = "Archive a Continuwuity database backup and local media";
      after = ["continuwuity-maintenance.service"];
      requires = ["continuwuity-maintenance.service"];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${weeklyArchive}/bin/continuwuity-weekly-archive";
      };
    };
  };

  systemd.timers = {
    continuwuity-maintenance = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "03:45";
        Persistent = true;
        RandomizedDelaySec = "15m";
      };
    };
    continuwuity-weekly-archive = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "Sun 04:30";
        Persistent = true;
        RandomizedDelaySec = "15m";
      };
    };
  };
}
