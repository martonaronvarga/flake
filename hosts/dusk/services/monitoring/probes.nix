{
  config,
  lib,
  pkgs,
  inventory,
  ...
}: let
  inherit (inventory) domain network radicle;
  inherit (config.services.prometheus) exporters;
  yaml = pkgs.formats.yaml {};
  http = {
    body ? null,
    host ? null,
    tls ? true,
    timeout ? "10s",
  }: {
    prober = "http";
    inherit timeout;
    http =
      {preferred_ip_protocol = "ip4";}
      // lib.optionalAttrs tls {fail_if_not_ssl = true;}
      // lib.optionalAttrs (body != null) {fail_if_body_not_matches_regexp = [body];}
      // lib.optionalAttrs (host != null) {
        headers.Host = host;
        tls_config.server_name = host;
      };
  };
  dns = server: {
    prober = "dns";
    timeout = "5s";
    dns = {
      preferred_ip_protocol = "ip4";
      ip_protocol_fallback = false;
      transport_protocol = "tcp";
      dns_over_tls = true;
      tls_config.server_name = server;
      query_name = domain;
      query_type = "A";
    };
  };
  modules =
    {
      public_website = http {body = "Marton";};
      public_vault = http {body = "Vaultwarden|Web Vault";};
      public_forge = http {body = "Forgejo|Personal software forge";};
      public_matrix_client = http {
        body = ''"versions"'';
        timeout = "15s";
      };
      public_matrix_federation = http {
        body = ''"server"'';
        timeout = "15s";
      };
      public_matrix_well_known_client = http {body = "matrix.${domain}";};
      public_matrix_well_known_server = http {body = "matrix.${domain}:443";};
      public_matrix_support = http {body = "@usu:${domain}";};
      backend_matrix = http {
        body = ''"versions"'';
        tls = false;
      };
      origin_website = http {host = domain;};
      origin_vault = http {host = "vault.${domain}";};
      origin_forge = http {host = "git.${domain}";};
      icmp_ipv4 = {
        prober = "icmp";
        timeout = "5s";
        icmp = {
          preferred_ip_protocol = "ip4";
          ip_protocol_fallback = false;
        };
      };
      dns_cloudflare_dot = dns "cloudflare-dns.com";
      dns_quad9_dot = dns "dns.quad9.net";
    }
    // lib.optionalAttrs radicle.enable {
      public_radicle_api = http {};
      public_radicle_explorer = http {body = "Radicle";};
      backend_radicle_api = http {tls = false;};
      tcp_connect = {
        prober = "tcp";
        timeout = "10s";
        tcp.preferred_ip_protocol = "ip4";
      };
    };
  node = name: address: port: {
    job_name = name;
    static_configs = [
      {
        targets = ["${address}:${toString port}"];
        labels.instance = name;
      }
    ];
  };
  probe = name: module: target: {
    job_name = "blackbox-${name}";
    metrics_path = "/probe";
    params.module = [module];
    scrape_interval = "1m";
    static_configs = [{targets = [target];}];
    relabel_configs = [
      {
        source_labels = ["__address__"];
        target_label = "__param_target";
      }
      {
        source_labels = ["__param_target"];
        target_label = "instance";
      }
      {
        target_label = "__address__";
        replacement = "127.0.0.1:${toString exporters.blackbox.port}";
      }
    ];
  };
in {
  services.prometheus = {
    scrapeConfigs =
      [
        (node "dusk" "127.0.0.1" exporters.node.port)
        (node "shade" network.shade.wireguard.address network.shade.ports.nodeExporter)
        (node "gloam" network.gloam.wireguard.address network.gloam.ports.nodeExporter)
        (probe "public-website" "public_website" "https://${domain}/")
        (probe "public-vault" "public_vault" "https://vault.${domain}/")
        (probe "public-forge" "public_forge" "https://git.${domain}/")
      ]
      ++ lib.optionals radicle.enable [
        # Exercise the same-origin API used by Explorer.
        (probe "public-radicle-api" "public_radicle_api" "https://${radicle.webDomain}/api/v1")
        (probe "public-radicle-explorer" "public_radicle_explorer" "https://${radicle.webDomain}/")
        (probe "public-radicle-seed" "tcp_connect" "${radicle.seedDomain}:${toString network.dusk.ports.radicleNode}")
        (probe "backend-radicle-api" "backend_radicle_api" "http://${network.dusk.wireguard.address}:${toString network.dusk.ports.radicleHttpd}/api/v1")
        (probe "backend-radicle-seed" "tcp_connect" "${network.dusk.wireguard.address}:${toString network.dusk.ports.radicleNode}")
      ]
      ++ [
        (probe "public-matrix-client" "public_matrix_client" "https://matrix.${domain}/_matrix/client/versions")
        (probe "public-matrix-federation" "public_matrix_federation" "https://matrix.${domain}/_matrix/federation/v1/version")
        (probe "public-matrix-well-known-client" "public_matrix_well_known_client" "https://${domain}/.well-known/matrix/client")
        (probe "public-matrix-well-known-server" "public_matrix_well_known_server" "https://${domain}/.well-known/matrix/server")
        (probe "public-matrix-support" "public_matrix_support" "https://${domain}/.well-known/matrix/support")
        (probe "backend-matrix-client" "backend_matrix" "http://${network.dusk.wireguard.address}:${toString network.dusk.ports.matrix}/_matrix/client/versions")
        (probe "origin-website" "origin_website" "https://${network.gloam.wireguard.address}/")
        (probe "origin-vault" "origin_vault" "https://${network.gloam.wireguard.address}/")
        (probe "origin-forge" "origin_forge" "https://${network.gloam.wireguard.address}/")
        (probe "gateway" "icmp_ipv4" "192.168.0.1")
        (probe "internet-cloudflare" "icmp_ipv4" "1.1.1.1")
        (probe "internet-quad9" "icmp_ipv4" "9.9.9.9")
        (probe "dns-cloudflare" "dns_cloudflare_dot" "1.1.1.1:853")
        (probe "dns-quad9" "dns_quad9_dot" "9.9.9.9:853")
      ];
    exporters.blackbox = {
      enable = true;
      listenAddress = "127.0.0.1";
      configFile = yaml.generate "blackbox.yml" {inherit modules;};
    };
  };
}
