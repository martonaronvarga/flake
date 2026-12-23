{
  config,
  lib,
  pkgs,
  inventory,
  ...
}: let
  inherit (inventory) matrixLab network radicle;
  missingBlackboxTargets = lib.concatMapStringsSep " or " (scrape: ''absent(up{job="${scrape.job_name}"})'') (
    lib.filter (scrape: lib.hasPrefix "blackbox-" scrape.job_name) config.services.prometheus.scrapeConfigs
  );
  yaml = pkgs.formats.yaml {};
  mkAlert = severity: {
    alert,
    expr,
    summary,
    for ? "5m",
  }: {
    inherit alert expr for;
    labels = {inherit severity;};
    annotations = {inherit summary;};
  };
  critical = mkAlert "critical";
  warning = mkAlert "warning";

  staleBackup = alert: metric: hours: name:
    warning {
      inherit alert;
      expr = ''(time() - ${metric}{job="dusk"} > ${toString hours} * 3600) or absent(${metric}{job="dusk"})'';
      for = "15m";
      summary = "${name} is missing or older than ${toString hours} hours";
    };

  rules =
    [
      (critical {
        alert = "DuskNodeExporterDown";
        expr = ''up{job="dusk"} == 0'';
        summary = "dusk node exporter is unreachable";
      })
      (critical {
        alert = "VaultwardenDown";
        expr = ''node_systemd_unit_state{name="vaultwarden.service", state="active"} != 1'';
        summary = "vaultwarden is not active on dusk";
      })
      (staleBackup "VaultwardenBackupStale" "vaultwarden_backup_last_success_seconds" 36 "Vaultwarden backup")
      (staleBackup "ForgejoDumpStale" "forgejo_dump_last_success_seconds" 36 "Forgejo dump")
      (staleBackup "ShadeResticStale" "shade_restic_last_success_seconds" 48 "Shade home snapshot on Dusk")
      (warning {
        alert = "VaultwardenBackupFailed";
        expr = ''node_systemd_unit_state{name="backup-vaultwarden.service", state="failed"} == 1'';
        summary = "vaultwarden backup unit failed on dusk";
      })
      (critical {
        alert = "ForgejoDown";
        expr = ''node_systemd_unit_state{name="forgejo.service", state="active"} != 1'';
        summary = "forgejo is not active on dusk";
      })
      (warning {
        alert = "ForgejoDumpFailed";
        expr = ''node_systemd_unit_state{name="forgejo-dump.service", state="failed"} == 1'';
        summary = "forgejo dump unit failed on dusk";
      })
      (warning {
        alert = "ForgejoRunnerDown";
        expr = ''node_systemd_unit_state{name="gitea-runner-dusk.service", state="active"} != 1'';
        for = "10m";
        summary = "the owner-scoped Forgejo runner is not active on dusk";
      })
    ]
    ++ lib.optionals radicle.enable [
      (critical {
        alert = "RadicleNodeDown";
        expr = ''node_systemd_unit_state{name="radicle-node.service", state="active"} != 1'';
        summary = "the Radicle seed node is not active on dusk";
      })
      (warning {
        alert = "RadicleHttpdDown";
        expr = ''node_systemd_unit_state{name="radicle-httpd.service", state="active"} != 1'';
        summary = "the Radicle HTTP API is not active on dusk";
      })
    ]
    ++ [
      (critical {
        alert = "ContinuwuityDown";
        expr = ''node_systemd_unit_state{name="continuwuity.service", state="active"} != 1'';
        summary = "Continuwuity is not active on dusk";
      })
      (warning {
        alert = "ContinuwuityMaintenanceFailed";
        expr = ''node_systemd_unit_state{name=~"continuwuity-(maintenance|weekly-archive)\\.service", state="failed"} == 1'';
        summary = "a Continuwuity maintenance unit failed on dusk";
      })
      (warning {
        alert = "ContinuwuityBackupStale";
        expr = "(time() - continuwuity_backup_last_success_seconds > 36 * 60 * 60) or absent(continuwuity_backup_last_success_seconds)";
        for = "15m";
        summary = "Continuwuity database backup is older than 36 hours";
      })
      (warning {
        alert = "ContinuwuityWeeklyArchiveStale";
        expr = "(time() - continuwuity_weekly_archive_last_success_seconds > 9 * 24 * 60 * 60) or absent(continuwuity_weekly_archive_last_success_seconds)";
        for = "15m";
        summary = "Continuwuity weekly archive is older than nine days";
      })
    ]
    ++ lib.optionals matrixLab.enable [
      (critical {
        alert = "MetascienceMatrixDown";
        expr = ''node_systemd_unit_state{name="matrix-synapse.service", state="active"} != 1 or node_systemd_unit_state{name="mautrix-slack.service", state="active"} != 1'';
        summary = "the metascience Synapse or Slack bridge service is not active on dusk";
      })
      (warning {
        alert = "MetascienceMatrixBackupFailed";
        expr = ''node_systemd_unit_state{name="matrix-backup.service", state="failed"} == 1'';
        summary = "the metascience Matrix database backup failed on dusk";
      })
      (warning {
        alert = "MetascienceMatrixBackupStale";
        expr = "(time() - matrix_backup_last_success_seconds > 36 * 60 * 60) or absent(matrix_backup_last_success_seconds)";
        for = "15m";
        summary = "the metascience Matrix database backup is older than 36 hours";
      })
    ]
    ++ [
      (warning {
        alert = "ResticBackupFailed";
        expr = ''node_systemd_unit_state{name=~"restic-backups-.*\\.service", name!~".*-sleep-inhibitor\\.service", state="failed"} == 1'';
        summary = "a restic backup unit failed on {{ $labels.instance }}";
      })
    ]
    ++ lib.optionals config.local.backups.removable.enable [
      (warning {
        alert = "DuskExternalBackupStale";
        expr = "(time() - dusk_external_backup_last_success_seconds > 14 * 24 * 60 * 60) or absent(dusk_external_backup_last_success_seconds)";
        for = "15m";
        summary = "dusk has no verified removable backup within fourteen days";
      })
    ]
    ++ [
      (warning {
        alert = "GloamScoutFailed";
        expr = ''gloam_a1_scout_status{instance="gloam"} == 2'';
        for = "2m";
        summary = "Gloam A1 scout stopped on a terminal error. Inspect its journal";
      })
      (warning {
        alert = "GloamScoutAcquired";
        expr = ''gloam_a1_scout_status{instance="gloam"} == 1'';
        for = "0s";
        summary = "Gloam acquired an A1 candidate. Verify and promote it manually";
      })
      (warning {
        alert = "GloamScoutTelemetryMissing";
        expr = ''absent(gloam_a1_scout_status{instance="gloam"}) or (gloam_a1_scout_status{instance="gloam"} == 0 and on(instance) (time() - gloam_a1_scout_updated_seconds{instance="gloam"} > 3600))'';
        summary = "Gloam A1 scout telemetry is missing or retries have stalled";
      })
      (warning {
        alert = "DuskPersistLowSpace";
        expr = ''node_filesystem_avail_bytes{job="dusk", mountpoint="/persist", fstype!~"tmpfs|overlay"} / node_filesystem_size_bytes{job="dusk", mountpoint="/persist", fstype!~"tmpfs|overlay"} < 0.20'';
        for = "15m";
        summary = "dusk /persist has less than 20% free space";
      })
      (warning {
        alert = "SmartdDown";
        expr = ''node_systemd_unit_state{name="smartd.service", state="active"} != 1'';
        for = "15m";
        summary = "smartd is not active on {{ $labels.instance }}";
      })
      (warning {
        alert = "AuditdDown";
        expr = ''node_systemd_unit_state{name="auditd.service", state="active"} != 1'';
        for = "15m";
        summary = "auditd is not active on {{ $labels.instance }}";
      })
      (warning {
        alert = "AppArmorDown";
        expr = ''node_systemd_unit_state{name="apparmor.service", state="active"} != 1'';
        for = "15m";
        summary = "apparmor is not active on {{ $labels.instance }}";
      })
      (warning {
        alert = "BtrfsScrubFailed";
        expr = ''node_systemd_unit_state{name=~"btrfs-scrub.*\\.service", state="failed"} == 1'';
        for = "15m";
        summary = "a Btrfs scrub unit failed on {{ $labels.instance }}";
      })
      (warning {
        alert = "ShadeExporterUnreachable";
        expr = ''up{job="shade"} == 0'';
        for = "36h";
        summary = "Shade has been unreachable for 36 hours, check laptop power and tunnel";
      })
      (warning {
        alert = "ShadeScrapeMissing";
        expr = ''absent_over_time(up{job="shade"}[30m])'';
        summary = "Shade scrape target is missing";
      })
      (warning {
        alert = "ShadeTelemetryMissing";
        expr = ''up{job="shade"} == 1 unless on(job, instance) ((time() - shade_telemetry_seconds < 600) and on(job, instance) shade_wireguard_handshake_seconds and on(job, instance) shade_gloam_mirror_success_seconds and on(job, instance) node_systemd_unit_state{name="wg-quick-${network.wireguard.interface}.service",state="active"})'';
        for = "15m";
        summary = "Shade tunnel or mirror telemetry is missing or stale";
      })
      (warning {
        alert = "ShadeHandshakeStale";
        expr = "(time() - shade_wireguard_handshake_seconds > 600) and on(job, instance) (time() - shade_telemetry_seconds < 600)";
        for = "10m";
        summary = "Shade WireGuard handshake is stale";
      })
      (warning {
        alert = "GloamStateMirrorStale";
        expr = "(time() - shade_gloam_mirror_success_seconds > 172800) and on(job, instance) (time() - shade_telemetry_seconds < 600)";
        for = "30m";
        summary = "Shade has no verified Gloam state refresh in 48 hours";
      })
      (warning {
        alert = "ShadeWireGuardDown";
        expr = ''node_systemd_unit_state{job="shade", name="wg-quick-${network.wireguard.interface}.service", state="active"} != 1'';
        for = "10m";
        summary = "shade WireGuard is not active";
      })
      (warning {
        alert = "PublicEndpointDown";
        expr = ''probe_success{job=~"blackbox-(public|origin|backend)-.*"} == 0'';
        for = "15m";
        summary = "public or origin probe failed for {{ $labels.instance }}";
      })
      (warning {
        alert = "BlackboxScrapeFailed";
        expr = ''up{job=~"blackbox-.*"} == 0'';
        summary = "Prometheus cannot scrape probe {{ $labels.job }} for {{ $labels.instance }}";
      })
      (warning {
        alert = "BlackboxProbeMetricMissing";
        expr = ''up{job=~"blackbox-.*"} == 1 unless on(job, instance) probe_success'';
        summary = "an expected Blackbox probe metric is missing";
      })
      (warning {
        alert = "BlackboxTargetMissing";
        expr = missingBlackboxTargets;
        summary = "the configured Blackbox target {{ $labels.job }} disappeared";
      })
      (critical {
        alert = "DuskGatewayDown";
        expr = ''probe_success{job="blackbox-gateway"} == 0'';
        for = "2m";
        summary = "dusk cannot reach its local gateway";
      })
      (critical {
        alert = "DuskInternetPathDown";
        expr = ''max(probe_success{job=~"blackbox-internet-.*"}) == 0'';
        for = "3m";
        summary = "dusk cannot reach independent internet targets by IP";
      })
      (warning {
        alert = "DuskDnsResolverDown";
        expr = ''probe_success{job=~"blackbox-dns-.*"} == 0'';
        summary = "encrypted DNS probe failed for {{ $labels.job }}";
      })
      (critical {
        alert = "DuskAllDnsResolversDown";
        expr = ''max(probe_success{job=~"blackbox-dns-.*"}) == 0'';
        for = "3m";
        summary = "all configured encrypted DNS resolvers are unreachable";
      })
      (critical {
        alert = "DuskWireGuardOriginDown";
        expr = ''max(probe_success{job=~"blackbox-origin-.*"}) == 0'';
        for = "3m";
        summary = "dusk cannot reach the gloam origin over WireGuard";
      })
      (warning {
        alert = "DuskEthernetCarrierChanged";
        expr = ''increase(node_network_carrier_changes_total{instance="dusk",device="enp0s31f6"}[10m]) > 0'';
        for = "1m";
        summary = "dusk Ethernet carrier changed in the last ten minutes";
      })
      (warning {
        alert = "PublicCertificateExpiring";
        expr = "probe_ssl_earliest_cert_expiry - time() < 21 * 24 * 60 * 60";
        for = "15m";
        summary = "TLS certificate expires within 21 days for {{ $labels.instance }}";
      })
    ];
in {
  services.prometheus.ruleFiles = [
    (yaml.generate "dusk-alerts.yml" {
      groups = [
        {
          name = "dusk-services";
          inherit rules;
        }
      ];
    })
  ];
}
