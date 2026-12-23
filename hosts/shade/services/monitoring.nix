{
  inventory,
  pkgs,
  ...
}: let
  metrics = "/var/lib/prometheus-node-exporter-textfiles";
  inherit (inventory) network;
in {
  services.prometheus.exporters.node = {
    enable = true;
    listenAddress = network.shade.wireguard.address;
    extraFlags = ["--collector.textfile.directory=${metrics}"];
    enabledCollectors = ["textfile" "systemd" "cpu" "diskstats" "filesystem" "loadavg" "meminfo" "netdev"];
    port = network.shade.ports.nodeExporter;
  };

  networking.firewall.interfaces.${network.wireguard.interface}.allowedTCPPorts = [
    network.shade.ports.nodeExporter
  ];

  systemd = {
    services = {
      prometheus-node-exporter = {
        after = ["wg-quick-${network.wireguard.interface}.service"];
        requires = ["wg-quick-${network.wireguard.interface}.service"];
      };
      shade-telemetry = {
        description = "Publish Shade tunnel and backup freshness";
        path = with pkgs; [coreutils gawk wireguard-tools];
        serviceConfig = {
          Type = "oneshot";
          ProtectSystem = "strict";
          ReadWritePaths = [metrics];
          NoNewPrivileges = true;
          CapabilityBoundingSet = ["CAP_NET_ADMIN" "CAP_DAC_READ_SEARCH"];
        };
        script = ''
          set -euo pipefail
          # Never export peer keys or state contents.
          handshake="$(wg show ${network.wireguard.interface} latest-handshakes | awk 'BEGIN { latest=0 } $2>latest {latest=$2} END {print latest}')"
          mirror=/persist/state/opentofu/gloam/capacity-mirror/current/metadata
          {
            echo "shade_telemetry_seconds $(date +%s)"
            echo "shade_wireguard_handshake_seconds $handshake"
            echo "shade_gloam_mirror_success_seconds $(stat -c %Y "$mirror" 2>/dev/null || echo 0)"
          } > ${metrics}/shade.prom.tmp
          mv -T ${metrics}/shade.prom.tmp ${metrics}/shade.prom
        '';
      };
    };
    tmpfiles.rules = ["d ${metrics} 0755 root root -"];
    timers.shade-telemetry = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "2m";
        OnUnitActiveSec = "2m";
      };
    };
  };
}
