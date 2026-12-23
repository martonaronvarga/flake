"""Version the private Ubuntu deployment inputs outside Git and the Nix store."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

# Both tracked and local files are needed to reproduce a deploy. No globs
# over live directories, no SSH material, tfvars, provider caches or state.
FILES = [
    "lib/gloamFirewall.nix", "parts/inventory.nix",
    "hosts/shade/services/gloam-state-snapshot.sh",
    "scripts/check-infra", "scripts/test-gloam-a1-retry",
    "scripts/deploy-gloam-a1-retry", "scripts/deploy-gloam-firewall",
    "scripts/deploy-gloam-forgejo-traffic", "scripts/deploy-gloam-radicle",
    "infra/opentofu/oci-edge/capacity/retry-launch.sh",
    *[f"infra/opentofu/oci-edge/{scope}/{name}"
      for scope in ("core", "capacity")
      for name in ("main.tf", "outputs.tf", "variables.tf", "versions.tf", ".terraform.lock.hcl")],
    *[f"infra/ubuntu/gloam/{name}" for name in (
        "README.local.md", "dusk-reachability", "dusk-reachability.service",
        "dusk-reachability.timer", "firewall.nix", "firewall.nft", "oci-a1-retry.service",
        "forgejo/README.md", "forgejo/cloudflare-realip.conf", "forgejo/traffic-http.conf",
        "forgejo/traffic-server.conf", "radicle/radicle-proxy.service", "radicle/radicle-proxy.socket",
        "radicle/radicle.martonaronvarga.dev.bootstrap.conf", "radicle/radicle.martonaronvarga.dev.conf",
        "radicle/seed.martonaronvarga.dev.bootstrap.conf", "radicle/seed.martonaronvarga.dev.conf",
    )],
]


def version(root, destination=None, *, files=FILES):
    digest = hashlib.sha256()
    for name in sorted(files):
        source = root / name
        if not source.is_file() or source.resolve() != source:
            raise SystemExit(f"Missing, symlinked or invalid file: {name}")
        content = source.read_bytes()
        executable = bool(source.stat().st_mode & 0o111)
        digest.update(f"{name}:{int(executable)}:".encode() + hashlib.sha256(content).digest())
        if destination:
            target = destination / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(content)
            target.chmod(0o700 if executable else 0o600)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("snapshot", "status", "list"):
        commands.add_parser(name)
    checkout = commands.add_parser("checkout")
    checkout.add_argument("version")
    checkout.add_argument("directory", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    repo = Path("/persist/home/usu/.local/share/gloam-ops")
    repo.mkdir(mode=0o700, exist_ok=True)
    if repo.resolve() != repo or repo.stat().st_uid != os.getuid() or repo.stat().st_mode & 0o077:
        raise SystemExit(f"Expected a private directory owned by the current user at {repo}")
    if args.command == "list":
        for path in sorted(repo.glob("?" * 64), key=lambda p: p.stat().st_mtime, reverse=True):
            print(path.name)
        return
    if args.command == "checkout":
        if len(args.version) != 64 or set(args.version) - set("0123456789abcdef"):
            raise SystemExit("Supply the full version from gloam-ops list")
        source = repo / args.version
        files = [name for name in FILES if (source / name).exists()]
        if not files or version(source, files=files) != args.version:
            raise SystemExit("Version failed verification")
        args.directory.mkdir(mode=0o700)
        if version(source, args.directory, files=files) != args.version:
            raise SystemExit("Contents changed during checkout")
        return
    root = Path(subprocess.check_output(["git", "rev-parse", "--show-toplevel"], text=True).strip()).resolve()
    if args.command == "snapshot":
        with tempfile.TemporaryDirectory(dir=repo) as tmp:
            stage = Path(tmp) / "files"
            key = version(root, stage)
            if not (repo / key).exists():
                stage.rename(repo / key)
    else:
        key = version(root)
    if not (repo / key).exists() or version(repo / key) != key:
        raise SystemExit(f"No verified snapshot for this version: {key}")
    print(key)


if __name__ == "__main__":
    main()
