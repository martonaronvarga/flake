{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  inherit (inventory) mail network;
  dashboards = import ./grafana-dashboards.nix {
    inherit lib pkgs;
    inherit (network.wireguard) interface;
  };
in {
  imports = [
    ./monitoring/probes.nix
    ./monitoring/rules.nix
    ./monitoring/notifications.nix
  ];
  services = {
    prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = network.dusk.ports.prometheus;
      alertmanagers = [
        {
          static_configs = [
            {
              targets = ["127.0.0.1:${toString config.services.prometheus.alertmanager.port}"];
            }
          ];
        }
      ];

      exporters.node = {
        enable = true;
        listenAddress = "127.0.0.1";
        enabledCollectors = ["systemd" "cpu" "diskstats" "filesystem" "loadavg" "meminfo" "netdev"];
        extraFlags = ["--collector.textfile.directory=/var/lib/prometheus-node-exporter-textfiles"];
        port = network.dusk.ports.nodeExporter;
      };
    };

    grafana = {
      enable = true;
      settings = {
        analytics.reporting_enabled = false;
        security = {
          admin_email = mail.alertRecipient;
          admin_password = "$__file{${config.age.secrets.grafana-admin-password.path}}";
          admin_user = "admin";
          secret_key = "$__file{${config.age.secrets.grafana-secret-key.path}}";
        };
        server = {
          domain = "dusk";
          http_addr = network.dusk.wireguard.address;
          http_port = network.dusk.ports.grafana;
          root_url = "http://${network.dusk.wireguard.address}:${toString network.dusk.ports.grafana}/";
        };
        users = {
          allow_org_create = false;
          allow_sign_up = false;
        };
      };

      provision = {
        enable = true;
        datasources.settings = {
          apiVersion = 1;
          prune = false;
          datasources = [
            {
              name = "Prometheus";
              type = "prometheus";
              access = "proxy";
              url = "http://127.0.0.1:${toString config.services.prometheus.port}";
              uid = "PBFA97CFB590B2093";
              isDefault = true;
              editable = false;
            }
          ];
        };
        dashboards.settings = {
          apiVersion = 1;
          providers = [
            {
              name = "dusk";
              type = "file";
              disableDeletion = false;
              allowUiUpdates = false;
              options.path = dashboards;
            }
          ];
        };
      };
    };

    journald.settings.Journal = {
      SystemMaxUse = "1G";
      MaxRetentionSec = "30day";
    };
  };

  environment.systemPackages = with pkgs; [
    htop
    iotop
    iftop
    nethogs
  ];

  networking.firewall.interfaces.${network.wireguard.interface}.allowedTCPPorts = [
    network.dusk.ports.grafana
  ];
}
