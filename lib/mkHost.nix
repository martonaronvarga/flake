{
  lib,
  inputs,
  withSystem,
}: {
  name,
  system,
  modules ? [],
  specialArgs ? {},
}: let
  pkgs = withSystem system ({pkgs, ...}: pkgs);
in
  inputs.nixpkgs.lib.nixosSystem {
    inherit system pkgs;

    specialArgs =
      {
        inherit inputs;
        inherit (inputs) self;
      }
      // specialArgs;

    modules =
      modules
      ++ [
        {
          networking.hostName = lib.mkDefault name;
        }
      ];
  }
