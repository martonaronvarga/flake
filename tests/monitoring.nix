{
  pkgs,
  self,
}: let
  inherit (pkgs) lib;
  inventory = import ../parts/inventory.nix;
  dusk = self.nixosConfigurations.dusk.config;
  variants = lib.cartesianProduct {
    matrixLab = [false true];
    removable = [false true];
    radicle = [false true];
  };
  # Render only the two monitoring modules, without evaluating eight systems.
  checkVariant = {
    matrixLab,
    removable,
    radicle,
  }: let
    args = {
      inherit lib pkgs;
      inventory = lib.recursiveUpdate inventory {
        matrixLab.enable = matrixLab;
        radicle.enable = radicle;
      };
    };
    probes = (import ../hosts/dusk/services/monitoring/probes.nix (args // {config = dusk;})).services.prometheus;
    alerts = import ../hosts/dusk/services/monitoring/rules.nix (args
      // {
        config = {
          services.prometheus = probes;
          local.backups.removable.enable = removable;
        };
      });
    file = lib.head alerts.services.prometheus.ruleFiles;
    checkAlert = name: enabled: ''test "$(grep -cw ${name} ${file} || true)" -eq ${
        if enabled
        then "1"
        else "0"
      }'';
    seedProbes = lib.filter (job: lib.hasInfix "-radicle-" job.job_name) probes.scrapeConfigs;
  in
    assert lib.assertMsg (lib.length seedProbes
      == (
        if radicle
        then 5
        else 0
      )) "Radicle probe selection disagrees with inventory"; ''
      promtool check rules ${file}
      blackbox_exporter --config.check --config.file ${probes.exporters.blackbox.configFile}
      ${checkAlert "MetascienceMatrixDown" matrixLab}
      ${checkAlert "MetascienceMatrixBackupFailed" matrixLab}
      ${checkAlert "MetascienceMatrixBackupStale" matrixLab}
      ${checkAlert "DuskExternalBackupStale" removable}
      ${checkAlert "RadicleNodeDown" radicle}
      ${checkAlert "RadicleHttpdDown" radicle}
    '';
  shadeSeries = name: values: {
    series = ''${name}{job="shade",instance="shade"}'';
    inherit values;
  };
  shadeAlert = summary: [
    {
      exp_labels = {
        job = "shade";
        instance = "shade";
        severity = "warning";
      };
      exp_annotations = {inherit summary;};
    }
  ];
  backupTests = name: metric: summary: let
    expected = withInstance: [
      {
        exp_labels =
          {
            job = "dusk";
            severity = "warning";
          }
          // lib.optionalAttrs withInstance {instance = "dusk";};
        exp_annotations = {inherit summary;};
      }
    ];
    check = eval_time: exp_alerts: {
      inherit eval_time exp_alerts;
      alertname = "${name}Stale";
    };
  in [
    {
      interval = "1m";
      input_series = [];
      alert_rule_test = [(check "16m" (expected false))];
    }
    {
      interval = "1m";
      input_series = [
        {
          series = ''${metric}{job="dusk",instance="dusk"}'';
          values = "0+0x3000";
        }
      ];
      alert_rule_test = [(check "24h" []) (check "50h" (expected true))];
    }
  ];
  fixtures = pkgs.writeText "dusk-alert-tests.json" (builtins.toJSON {
    rule_files = map toString dusk.services.prometheus.ruleFiles;
    evaluation_interval = "1m";
    tests =
      (backupTests "VaultwardenBackup" "vaultwarden_backup_last_success_seconds" "Vaultwarden backup is missing or older than 36 hours")
      ++ (backupTests "ForgejoDump" "forgejo_dump_last_success_seconds" "Forgejo dump is missing or older than 36 hours")
      ++ (backupTests "ShadeRestic" "shade_restic_last_success_seconds" "Shade home snapshot on Dusk is missing or older than 48 hours")
      ++ [
        {
          interval = "1m";
          input_series = [
            (shadeSeries "up" "0+0x2165")
          ];
          alert_rule_test = [
            {
              eval_time = "12h";
              alertname = "ShadeExporterUnreachable";
              exp_alerts = [];
            }
            {
              eval_time = "36h1m";
              alertname = "ShadeExporterUnreachable";
              exp_alerts = shadeAlert "Shade has been unreachable for 36 hours, check laptop power and tunnel";
            }
          ];
        }
        {
          interval = "1m";
          input_series = [
            (shadeSeries "up" "1+0x45")
            (shadeSeries "shade_telemetry_seconds" "0+60x45")
            (shadeSeries "shade_gloam_mirror_success_seconds" "-180000+0x45")
          ];
          alert_rule_test = [
            {
              eval_time = "16m";
              alertname = "ShadeTelemetryMissing";
              exp_alerts = shadeAlert "Shade tunnel or mirror telemetry is missing or stale";
            }
            {
              eval_time = "31m";
              alertname = "GloamStateMirrorStale";
              exp_alerts = shadeAlert "Shade has no verified Gloam state refresh in 48 hours";
            }
          ];
        }
        {
          interval = "1m";
          input_series = [
            (shadeSeries "up" "1+0x30")
            (shadeSeries "shade_telemetry_seconds" "0+60x30")
            (shadeSeries "shade_wireguard_handshake_seconds" "0+0x30")
            (shadeSeries "shade_gloam_mirror_success_seconds" "0+0x30")
            {
              series = ''node_systemd_unit_state{job="shade",instance="shade",name="wg-quick-${inventory.network.wireguard.interface}.service",state="active"}'';
              values = "1+0x30";
            }
          ];
          alert_rule_test = [
            {
              eval_time = "22m";
              alertname = "ShadeTelemetryMissing";
              exp_alerts = [];
            }
            {
              eval_time = "22m";
              alertname = "ShadeHandshakeStale";
              exp_alerts = shadeAlert "Shade WireGuard handshake is stale";
            }
          ];
        }
        {
          interval = "1m";
          input_series = [
            {
              series = ''up{job="blackbox-public-website",instance="https://test.invalid/"}'';
              values = "0+0x20";
            }
            {
              series = ''up{job="blackbox-public-vault",instance="https://vault.test.invalid/"}'';
              values = "1+0x20";
            }
            {
              series = ''up{job="blackbox-public-forge",instance="https://forge.test.invalid/"}'';
              values = "1+0x20";
            }
            {
              series = ''probe_success{job="blackbox-public-forge",instance="https://forge.test.invalid/"}'';
              values = "0+0x20";
            }
          ];
          alert_rule_test = [
            {
              eval_time = "6m";
              alertname = "BlackboxScrapeFailed";
              exp_alerts = [
                {
                  exp_labels = {
                    job = "blackbox-public-website";
                    instance = "https://test.invalid/";
                    severity = "warning";
                  };
                  exp_annotations.summary = "Prometheus cannot scrape probe blackbox-public-website for https://test.invalid/";
                }
              ];
            }
            {
              eval_time = "6m";
              alertname = "BlackboxProbeMetricMissing";
              exp_alerts = [
                {
                  exp_labels = {
                    job = "blackbox-public-vault";
                    instance = "https://vault.test.invalid/";
                    severity = "warning";
                  };
                  exp_annotations.summary = "an expected Blackbox probe metric is missing";
                }
              ];
            }
            {
              eval_time = "16m";
              alertname = "PublicEndpointDown";
              exp_alerts = [
                {
                  exp_labels = {
                    job = "blackbox-public-forge";
                    instance = "https://forge.test.invalid/";
                    severity = "warning";
                  };
                  exp_annotations.summary = "public or origin probe failed for https://forge.test.invalid/";
                }
              ];
            }
          ];
        }
      ];
  });
in
  pkgs.runCommand "dusk-monitoring-tests" {nativeBuildInputs = [pkgs.prometheus.cli pkgs.prometheus-blackbox-exporter];} ''
    ${lib.concatMapStringsSep "\n" checkVariant variants}
    promtool test rules ${fixtures}
    touch "$out"
  ''
