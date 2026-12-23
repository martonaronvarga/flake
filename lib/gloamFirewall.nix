# Standalone evaluation also renders the private Ubuntu deployment template.
inventory: let
  inherit (inventory) network matrixLab radicle rfcs;
  inherit (network) dusk shade wireguard;
  inherit (wireguard) interface;
  inherit (dusk) ports;
  when = enabled: values:
    if enabled
    then values
    else [];
  ordered = builtins.sort builtins.lessThan;
  portList = values: builtins.concatStringsSep ", " (map toString values);
  toDusk = ordered (
    [22 ports.website ports.vaultwarden ports.forgejo ports.forgejoSsh ports.grafana ports.matrix]
    ++ when rfcs.enable [ports.rfcs]
    ++ when matrixLab.enable [ports.matrixLab]
    ++ when radicle.enable [ports.radicleNode ports.radicleHttpd ports.radicleExplorer]
  );
  toShade = ordered ([shade.ports.nodeExporter] ++ when radicle.enable [shade.ports.radicleNode]);
  peer = source: destination: ''iifname "${interface}" oifname "${interface}" ip saddr ${source} ip daddr ${destination}'';
  tcp = source: destination: values: ''${peer source.wireguard.address destination.wireguard.address} tcp dport { ${portList values} } accept'';
in {
  inherit toDusk toShade;
  publicTcp = [80 443] ++ when radicle.enable [ports.radicleNode];
  forwardRules = [
    (tcp shade dusk toDusk)
    (tcp dusk shade toShade)
    ''${peer wireguard.subnet wireguard.subnet} ip protocol icmp accept''
  ];
}
