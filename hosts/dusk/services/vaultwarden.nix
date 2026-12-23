{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  inherit (inventory) domain network;
  vaultwardenDomain = "vault.${domain}";
  vaultwardenEnvGuard = pkgs.writeShellApplication {
    name = "vaultwarden-env-guard";
    runtimeInputs = [pkgs.jq];
    text = ''
      # systemd has already parsed both EnvironmentFiles for this command.
      if [[ "''${SIGNUPS_ALLOWED:-}" != false || "''${INVITATIONS_ALLOWED:-}" != false ||
        -n "''${SIGNUPS_DOMAINS_WHITELIST:-}" || -v ADMIN_TOKEN ||
        "''${DISABLE_ADMIN_TOKEN:-false}" != false ||
        "''${DATA_FOLDER:-}" != /var/lib/vaultwarden || -n "''${CONFIG_FILE:-}" || -n "''${ENV_FILE:-}" ]]; then
        echo 'Vaultwarden environment violates the signup or admin policy.' >&2
        exit 1
      fi

      settings="$DATA_FOLDER/config.json"
      if [[ -e "$settings" ]] && ! jq -e '
        type == "object" and
        (.signups_allowed | . == null or . == false) and
        (.invitations_allowed | . == null or . == false) and
        (.signups_domains_whitelist | . == null or . == "") and
        (.admin_token == null) and
        (.disable_admin_token | . == null or . == false)
      ' "$settings" >/dev/null 2>&1; then
        echo 'Vaultwarden config.json violates the signup or admin policy.' >&2
        exit 1
      fi
    '';
  };
in {
  services.vaultwarden = {
    enable = true;
    dbBackend = "sqlite";
    environmentFile = config.age.secrets.vaultwarden-env.path;
    backupDir = "/persist/backups/vaultwarden";
    config = {
      DOMAIN = "https://${vaultwardenDomain}";
      ENABLE_WEBSOCKET = true;
      INVITATIONS_ALLOWED = false;
      ROCKET_ADDRESS = network.dusk.wireguard.address;
      ROCKET_PORT = network.dusk.ports.vaultwarden;
      SIGNUPS_ALLOWED = false;
    };
  };

  # The upstream job copies attachments after the SQLite backup. A failed
  # copy must leave the previous success time intact.
  systemd.services.backup-vaultwarden.serviceConfig.ExecStartPost = let
    dir = config.services.vaultwarden.backupDir;
  in "${pkgs.coreutils}/bin/touch -r ${dir}/db.sqlite3 ${dir}/.last-success";

  systemd.services.vaultwarden = {
    after = ["wg-quick-${network.wireguard.interface}.service"];
    requires = ["wg-quick-${network.wireguard.interface}.service"];
    serviceConfig.ExecStartPre = lib.mkBefore [
      (lib.getExe vaultwardenEnvGuard)
    ];
  };

  networking.firewall.interfaces.${network.wireguard.interface}.allowedTCPPorts = [
    network.dusk.ports.vaultwarden
  ];
}
