{
  pkgs,
  self,
}: let
  shade = self.nixosConfigurations.shade.config;
  home = shade.home-manager.users.usu;
  patterns = pkgs.writeText "shade-restic-excludes" (builtins.concatStringsSep "\n" shade.services.restic.backups.shade-to-dusk.exclude);
  cargoConfig = pkgs.writeText "shade-cargo-config" home.home.file.".cargo/config.toml".text;
in
  pkgs.runCommand "shade-cache-policy" {
    nativeBuildInputs = [pkgs.cargo pkgs.restic pkgs.python3];
  } ''
    export HOME="$TMPDIR/home" CARGO_HOME="$TMPDIR/cargo"
    mkdir -p "$HOME" "$CARGO_HOME" project/src
    cp ${cargoConfig} "$CARGO_HOME/config.toml"
    printf '[package]\nname="probe"\nversion="0.1.0"\nedition="2021"\n' >project/Cargo.toml
    touch project/src/lib.rs
    cargo metadata --manifest-path project/Cargo.toml --offline --format-version 1 --no-deps | python3 -c '
    import json, sys
    d = json.load(sys.stdin)
    assert d["target_directory"].endswith("/project/target")
    assert d["build_directory"].startswith("/persist/cache/usu/cargo/build/")
    '
    export RESTIC_REPOSITORY="$TMPDIR/repo" RESTIC_PASSWORD=fixture
    restic init
    mkdir -p fixture/target/{debug,release,experiment} fixture/results fixture/.cache
    touch fixture/target/{debug,release}/discard fixture/target/experiment/evidence fixture/results/retain fixture/.cache/discard
    restic backup --exclude-file ${patterns} fixture
    restic ls latest >listing
    grep -q '/target/experiment/evidence$' listing
    grep -q '/results/retain$' listing
    if grep -q '/discard$' listing; then exit 1; fi
    python3 -B ${./shade-cache.py} ${../hosts/shade/cache-clean.py}
    touch "$out"
  ''
