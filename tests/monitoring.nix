{
  pkgs,
  self,
}: let
  fixtures = pkgs.writeText "dusk-alert-tests.json" (builtins.toJSON {
    rule_files = map toString self.nixosConfigurations.dusk.config.services.prometheus.ruleFiles;
    evaluation_interval = "1m";
    tests = [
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
  pkgs.runCommand "dusk-monitoring-tests" {nativeBuildInputs = [pkgs.prometheus.cli];} ''
    promtool test rules ${fixtures}
    touch "$out"
  ''
