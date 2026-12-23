{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.local.networking.wireguardClient;
in {
  options.local.networking.wireguardClient = {
    enable = lib.mkEnableOption "a WireGuard client tunnel";

    interface = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "wg0";
      description = "WireGuard interface name.";
    };

    addresses = lib.mkOption {
      type = lib.types.nonEmptyListOf lib.types.nonEmptyStr;
      description = "Local WireGuard interface addresses in CIDR notation.";
    };

    privateKeyFile = lib.mkOption {
      type = lib.types.externalPath;
      description = "Runtime path of the local WireGuard private key.";
    };

    dns = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Optional DNS servers installed on the wg-quick interface.";
    };

    mtu = lib.mkOption {
      type = lib.types.nullOr (lib.types.ints.between 1 65535);
      default = null;
      description = "Maximum IP packet size on the tunnel. Null lets wg-quick select it.";
    };

    peers = lib.mkOption {
      type = lib.types.nonEmptyListOf (lib.types.submodule {
        options = {
          publicKey = lib.mkOption {
            type = lib.types.nonEmptyStr;
            description = "Remote peer public key.";
          };

          endpoint = lib.mkOption {
            type = lib.types.nonEmptyStr;
            description = "Remote peer endpoint in host:port form.";
          };

          allowedIPs = lib.mkOption {
            type = lib.types.nonEmptyListOf lib.types.nonEmptyStr;
            description = "Allowed IP ranges routed through this peer.";
          };

          persistentKeepalive = lib.mkOption {
            type = lib.types.nullOr (lib.types.ints.between 0 65535);
            default = null;
            description = "Optional persistent keepalive interval in seconds.";
          };
        };
      });
      description = "WireGuard peers for this client.";
    };

    routeGuard = {
      targets = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Addresses that must keep routing through the WireGuard interface.";
      };

      onBootSec = lib.mkOption {
        type = lib.types.nonEmptyStr;
        default = "2m";
        description = "Initial route guard timer delay.";
      };

      onUnitActiveSec = lib.mkOption {
        type = lib.types.nonEmptyStr;
        default = "5m";
        description = "Route guard repeat interval.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    networking.wg-quick.interfaces.${cfg.interface} = {
      address = cfg.addresses;
      inherit (cfg) privateKeyFile;
      inherit (cfg) dns mtu;
      peers = map (peer:
        {
          inherit (peer) publicKey endpoint allowedIPs;
        }
        // lib.optionalAttrs (peer.persistentKeepalive != null) {
          inherit (peer) persistentKeepalive;
        })
      cfg.peers;
    };

    environment.systemPackages =
      [pkgs.wireguard-tools]
      ++ lib.optional (cfg.routeGuard.targets != []) (pkgs.writeShellApplication {
        name = "wireguard-diagnose";
        runtimeInputs = with pkgs; [iproute2 wireguard-tools coreutils gawk];
        text = ''
          iface=${lib.escapeShellArg cfg.interface}
          ip link show dev "$iface"
          endpoints="$(wg show "$iface" endpoints)"
          while read -r _ endpoint; do
            case "$endpoint" in
              "" | "(none)") continue ;;
            esac
            host="''${endpoint%:*}"
            host="''${host#[}"
            host="''${host%]}"
            printf '\nOuter route to %s\n' "$endpoint"
            ip route get "$host" || true
          done <<< "$endpoints"

          targets=(${lib.escapeShellArgs cfg.routeGuard.targets})
          for target in "''${targets[@]}"; do
            printf '\nInner route to %s\n' "$target"
            ip route get "$target" || true
          done

          printf '\nHandshake ages and transfer counters\n'
          wg show "$iface" latest-handshakes | awk -v now="$(date +%s)" \
            '{ if ($2 > 0) print $1, now - $2, "seconds ago"; else print $1, "never" }'
          wg show "$iface" transfer
        '';
      });

    environment.etc."NetworkManager/dispatcher.d/70-wireguard-route-guard" = lib.mkIf (config.networking.networkmanager.enable && cfg.routeGuard.targets != []) {
      source = pkgs.writeShellScript "wireguard-network-change" ''
        case "$2" in
          up|vpn-up|vpn-down|dhcp4-change|connectivity-change)
            ${pkgs.systemd}/bin/systemctl --no-block start wireguard-route-guard.service
            ;;
        esac
      '';
    };

    systemd.services.wireguard-route-guard = lib.mkIf (cfg.routeGuard.targets != []) {
      description = "Check WireGuard routes after network changes";
      after = ["wg-quick-${cfg.interface}.service" "network-online.target"];
      wants = ["network-online.target"];
      path = with pkgs; [iproute2 systemd coreutils wireguard-tools gnugrep];
      serviceConfig = {
        Type = "oneshot";
        RuntimeDirectory = "wireguard-route-guard";
        RuntimeDirectoryPreserve = "yes";
      };
      script = ''
        set -euo pipefail
        exec ${pkgs.bash}/bin/bash ${../scripts/wireguard-route-guard.sh} \
          ${lib.escapeShellArgs ([cfg.interface] ++ cfg.routeGuard.targets)}
      '';
    };

    systemd.timers.wireguard-route-guard = lib.mkIf (cfg.routeGuard.targets != []) {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = cfg.routeGuard.onBootSec;
        OnUnitActiveSec = cfg.routeGuard.onUnitActiveSec;
        Unit = "wireguard-route-guard.service";
      };
    };
  };
}
