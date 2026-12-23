{
  inputs,
  lib,
  self,
  ...
}: let
  inventory = import ./inventory.nix;
  inherit (inventory) network;
  commonModules = [
    inputs.disko.nixosModules.default
    inputs.impermanence.nixosModules.impermanence
    inputs.agenix.nixosModules.default
    inputs.nix-topology.nixosModules.default
    ../profiles/nixos/base.nix
    ../modules/nixos/topology.nix
    ../modules/nixos/host-hardening.nix
  ];
  laptopModules =
    commonModules
    ++ [
      inputs.lanzaboote.nixosModules.lanzaboote
      ../modules/nixos/boot-security.nix
      ../modules/nixos/services/restic-sftp.nix
      ../profiles/nixos/wireguard-client.nix
    ];
  hostRegistry = {
    shade = {
      system = "x86_64-linux";
      tags = ["laptop" "desktop" "personal"];
      modules =
        laptopModules
        ++ [
          inputs.home-manager.nixosModules.home-manager
          inputs.nixos-hardware.nixosModules.lenovo-thinkpad-x1-6th-gen
          ../modules/nixos/home-manager.nix
          ../profiles/nixos/laptop.nix
          ../profiles/nixos/desktop.nix
          ../profiles/nixos/niri.nix
          ../hosts/shade
        ];
    };

    dusk = {
      system = "x86_64-linux";
      tags = ["laptop-server" "server" "edge"];
      modules =
        laptopModules
        ++ [
          inputs.elte-metascience-matrix.nixosModules.default
          ../profiles/nixos/laptop-server.nix
          ../modules/nixos/services/removable-restic.nix
          ../hosts/dusk
        ];
      deployment = {
        targetHost = network.dusk.wireguard.address;
        targetPort = 22;
        targetUser = "usu";
        privilegeEscalationCommand = ["sudo" "-H" "--"];
        sshOptions = ["-F" "/dev/null"];
        buildOnTarget = false;
        allowLocalDeployment = true;
      };
    };

    gloam = {
      system = "aarch64-linux";
      tags = ["oracle" "server" "edge"];
      modules =
        commonModules
        ++ [
          ../profiles/nixos/headless.nix
          ../profiles/nixos/server.nix
          ../hosts/gloam
        ];
      # Installation candidate only: the live Gloam is Ubuntu on x86_64.
      # Add deployment metadata after an explicit NixOS migration.
    };
  };

  mkConfiguration = name: host:
    self.lib.mkHost {
      inherit name;
      inherit (host) system modules;
      specialArgs = {
        inherit inventory;
      };
    };
in {
  _module.args = {
    inherit hostRegistry inventory;
  };

  flake = {
    nixosConfigurations = lib.mapAttrs mkConfiguration hostRegistry;
  };

  perSystem = {system, ...}: {
    packages = lib.mapAttrs (
      name: _: self.nixosConfigurations.${name}.config.system.build.toplevel
    ) (lib.filterAttrs (_: host: host.system == system) hostRegistry);
  };
}
