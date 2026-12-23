{
  config,
  inventory,
  ...
}: let
  inherit (inventory) network;
  inherit (config.networking) hostName;
  inherit (network) gloam;
in {
  imports = [../../modules/nixos/services/wireguard-client.nix];
  local.networking.wireguardClient = {
    enable = true;
    interface = network.wireguard.interface;
    addresses = [network.${hostName}.wireguard.cidr];
    privateKeyFile = config.age.secrets."${hostName}-wg-private-key".path;
    peers = [
      {
        publicKey = gloam.wireguard.publicKey;
        endpoint = "${gloam.publicIp}:${toString gloam.wireguard.port}";
        allowedIPs = [network.wireguard.subnet];
        persistentKeepalive = 25;
      }
    ];
  };
}
