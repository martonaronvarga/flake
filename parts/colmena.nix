{
  hostRegistry,
  inventory,
  inputs,
  lib,
  self,
  ...
}: let
  deployableHosts = lib.filterAttrs (_: host: host ? deployment) hostRegistry;

  mkNode = name: host: let
    systemConfig = self.nixosConfigurations.${name}.config;
  in {
    imports = host.modules;

    networking.hostName = lib.mkDefault name;
    # Colmena uses eval-config directly, bypassing nixosSystem's flake metadata.
    nixpkgs.flake.source = systemConfig.nixpkgs.flake.source;
    system.nixos = {inherit (systemConfig.system.nixos) revision versionSuffix;};
    deployment =
      host.deployment
      // {
        tags = host.tags or [];
      };
  };

  hive = inputs.colmena.lib.makeHive ({
      meta = {
        nixpkgs = self.nixosConfigurations.dusk.pkgs;
        nodeNixpkgs = lib.mapAttrs (name: _: self.nixosConfigurations.${name}.pkgs) deployableHosts;
        specialArgs = {
          inherit inputs inventory self;
        };
      };
    }
    // lib.mapAttrs mkNode deployableHosts);
in {
  flake.colmenaHive = hive;
}
