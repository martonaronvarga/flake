{
  inventory,
  osConfig,
  lib,
  pkgs,
  ...
}: let
  inherit (inventory) network;
  passphrase = osConfig.age.secrets.radicle-user-passphrase.path;
  startRadicle = pkgs.writeShellScript "start-radicle-node" ''
    set -eu
    RAD_PASSPHRASE="$(< ${lib.escapeShellArg passphrase})"
    export RAD_PASSPHRASE
    exec ${lib.getExe' pkgs.radicle-node "radicle-node"} \
      --force \
      --listen ${network.shade.wireguard.address}:${toString network.shade.ports.radicleNode}
  '';
in
  lib.mkIf inventory.radicle.enable {
    home.packages = with pkgs; [
      radicle-node
      radicle-tui
    ];

    systemd.user.services.radicle-node = {
      Unit = {
        Description = "Personal Radicle node";
        Documentation = "https://radicle.xyz/guides/user/";
        After = ["network-online.target"];
        Wants = ["network-online.target"];
        ConditionPathExists = "%h/.radicle/keys/radicle";
        ConditionPathExistsGlob = passphrase;
      };
      Service = {
        ExecStart = startRadicle;
        Environment = [
          "RAD_HOME=%h/.radicle"
          "RUST_LOG=info"
        ];
        Restart = "on-failure";
        RestartSec = 10;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = "read-only";
        ReadWritePaths = ["%h/.radicle"];
      };
      Install.WantedBy = ["default.target"];
    };
  }
