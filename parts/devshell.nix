{
  inputs,
  lib,
  hostRegistry,
  ...
}: {
  perSystem = {
    pkgs,
    system,
    ...
  }: {
    packages =
      {
        check-fast = pkgs.writeShellApplication {
          name = "check-fast";
          runtimeInputs = with pkgs; [
            alejandra
            statix
            deadnix
            shellcheck
            python3
            bash
            coreutils
            gnugrep
            util-linux
            jq
            git
          ];
          text = ''
            cd "$(git rev-parse --show-toplevel)"
            alejandra --check .
            statix check .
            deadnix --fail .
            sync=modules/home/programs/email/scripts/mail-sync.sh
            mirror=hosts/shade/services/gloam-state-snapshot.sh
            route=modules/nixos/scripts/wireguard-route-guard.sh
            shellcheck hosts/dusk/services/backup-freshness.sh "$sync" "$mirror" "$route" tests/route-guard.sh
            bash tests/route-guard.sh "$route"
            python3 -B tests/service-scripts.py "$sync" "$mirror"
            python3 -B tests/shade-cache.py hosts/shade/cache-clean.py
          '';
        };
        check-host = pkgs.writeShellApplication {
          name = "check-host";
          runtimeInputs = [pkgs.git pkgs.nix];
          text = ''
            cd "$(git rev-parse --show-toplevel)"
            case "$*" in
              ${lib.concatStringsSep "|" (lib.attrNames hostRegistry)}) ;;
              *) echo "Usage: check-host {${lib.concatStringsSep "|" (lib.attrNames hostRegistry)}}" >&2; exit 2 ;;
            esac
            nix eval --no-write-lock-file --raw ".#nixosConfigurations.$1.config.system.build.toplevel.drvPath"
            echo
          '';
        };
        gloam-ops = pkgs.writeShellApplication {
          name = "gloam-ops";
          runtimeInputs = [pkgs.git pkgs.python3];
          text = ''
            exec python3 -I -B ${../scripts/gloam-ops.py} "$@"
          '';
        };
      }
      // lib.optionalAttrs (system == "x86_64-linux") {
        # Run reviewed code on the local Linux VM host. CI containers must
        # never get access to a privileged runner or the host daemon.
        check-vms = pkgs.writeShellApplication {
          name = "check-vms";
          runtimeInputs = [pkgs.git pkgs.nix];
          text = ''
            cd "$(git rev-parse --show-toplevel)"
            exec nix build --no-link --no-write-lock-file --builders "" --max-jobs 1 \
              .#checks.x86_64-linux.rollback .#checks.x86_64-linux.rootless-ci
          '';
        };
      };

    devShells.default = pkgs.mkShell {
      name = "flake-dev";
      packages = with pkgs; [
        # Nix tools
        nix
        nix-tree
        nix-du
        nix-index
        alejandra
        deadnix
        nix-output-monitor
        dix
        statix
        shellcheck
        python3
        nil
        git-cliff
        zsh

        # Deployment
        inputs.colmena.packages.${system}.colmena
        inputs.agenix.packages.${system}.default
        opentofu
        oci-cli
        openssh

        # General
        git
        coreutils-full
        traceroute
        iproute2
        tcpdump
        jq
      ];

      shellHook = ''
        echo "flake devshell"
        echo "availables:"
        echo "  nix-tree, nix-du, nix-index, alejandra, deadnix, statix, nom, dix, nil, git-cliff"
        echo "  colmena, agenix, opentofu, oci-cli, openssh"
        echo "  git, coreutils, traceroute, iproute2, tcpdump, jq"

        if [ -z "''${FLAKE_DEV_ZSH:-}" ] && [ -n "''${PS1:-}" ] && command -v zsh >/dev/null 2>&1; then
          export FLAKE_DEV_ZSH=1
          exec zsh
        fi
      '';
    };
  };
}
