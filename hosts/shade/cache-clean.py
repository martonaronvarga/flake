"""Shade cache maintenance. Reporting is the default, --apply enables eviction."""
import argparse
from contextlib import ExitStack
import fcntl
import os
from pathlib import Path
import shutil
import stat
import time

ROOT = Path("/persist/cache/usu")
GIB = 1024**3
DAY = 86400
# Only software-owned leaves. In particular never traverse all of XDG_CACHE_HOME.
# Units are evicted oldest-first, keeping recent and busy ones even over budget.
GROUPS = {
    "cargo": (40, ("cargo/build/*/*", "cargo/bench/*")),
    "registry": (5, ("cargo/registry/src/*/*",)),
    "zig": (3, ("zig/o/*", "zig/z", "zig/h")),
    "python": (5, ("python/pip/http-v2", "python/pip/wheels", "python/uv")),
    "npm": (3, ("npm/_cacache", "npm/_npx/*")),
    "general": (12, ("go/build", "ccache", "xdg/mozilla/firefox/*/cache2",
                     "xdg/mesa_shader_cache", "xdg/fontconfig", "xdg/matplotlib")),
    "models": (30, ("models/hub/models--*", "models/xet")),
}
TOOLS = {
    "cargo": {"cargo", "rustc", "rustdoc", "rust-analyzer", "cargo-clippy"},
    "zig": {"zig", "zls"}, "python": {"pip", "pip3", "uv"},
    "npm": {"npm", "npx", "node", "codex"},
    "general": {"firefox", ".firefox-wrappe", "go", "ccache", "cmake"},
    "models": {"hf", "huggingface-cli", "ollama", "python", "python3"},
}


def verify_root(root):
    parent = root.parent
    if (root.resolve() != root or parent.stat().st_ino != 256
            or parent.stat().st_dev == parent.parent.stat().st_dev
            or root.stat().st_dev != parent.stat().st_dev
            or root.stat().st_uid != os.getuid() or os.getuid() == 0):
        raise SystemExit("Expected the user directory on a separate Btrfs cache subvolume")


def activity(root):
    commands, paths = set(), set()
    for proc in Path("/proc").glob("[0-9]*"):
        try:
            if proc.stat().st_uid != os.getuid() or proc.name == str(os.getpid()):
                continue
            commands.add((proc / "comm").read_text().strip())
            for link in [proc / "cwd", proc / "exe", *(proc / "fd").glob("*")]:
                try:
                    path = Path(os.readlink(link))
                except OSError:
                    continue
                if path.is_relative_to(root):
                    paths.add(path)
            with (proc / "maps").open(errors="replace") as maps:
                for line in maps:
                    if str(root) in line:
                        paths.add(Path(line.split(None, 5)[-1].strip()))
        except (OSError, UnicodeError):
            continue
    return commands, paths


def busy(group, path, active):
    commands, opened = active
    tools = TOOLS["cargo" if group == "registry" else group]
    return bool(tools & commands) or any(p.is_relative_to(path) for p in opened)


def measure(path):
    device = path.stat().st_dev
    newest, size = path.stat().st_mtime, 0
    for directory, dirs, files in os.walk(path, onerror=fail):
        for name in dirs + files:
            info = os.lstat(os.path.join(directory, name))
            if stat.S_ISDIR(info.st_mode) and (info.st_ino == 256 or info.st_dev != device):
                raise ValueError("Nested subvolume")
            newest = max(newest, info.st_mtime)
            size += info.st_blocks * 512
    return newest, size


def fail(error):
    raise error


def entries(root, group, patterns):
    for pattern in patterns:
        for path in root.glob(pattern):
            if (not path.is_dir() or path.resolve() != path or
                    path.stat().st_dev != root.stat().st_dev or path.stat().st_ino == 256):
                continue
            if group == "registry":
                archive = root / "cargo/registry/cache" / path.parent.name / (path.name + ".crate")
                if not (path / ".cargo-ok").is_file() or not archive.is_file():
                    continue
            try:
                newest, size = measure(path)
            except (FileNotFoundError, PermissionError, ValueError):
                continue
            yield newest, size, path


def registry_locked(stack):
    # Coordinate with Cargo even when /proc visibility is limited.
    try:
        for name in (".package-cache", ".package-cache-mutate"):
            lock = stack.enter_context((Path.home() / ".cargo" / name).open("rb"))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return False
    return True


def cleanup(root, apply=False, free=None):
    if free is None:
        free = lambda: shutil.disk_usage(root).free
    pressure = free() < 80 * GIB
    now = time.time()
    active = activity(root)
    for group, (budget, patterns) in GROUPS.items():
        items = sorted(entries(root, group, patterns))
        total = sum(size for _, size, _ in items)
        print(f"{group} {total / GIB:.2f} GiB / {budget} GiB", flush=True)
        for newest, size, path in items:
            pressure = pressure and free() < 120 * GIB
            age = (now - newest) / DAY
            if age < 1 or (not pressure and total <= budget * GIB and
                           (group != "cargo" or age < 30)):
                continue
            if busy(group, path, active):
                continue
            with ExitStack() as stack:
                try:
                    if group == "registry":
                        if apply and not registry_locked(stack):
                            continue
                        archive = root / "cargo/registry/cache" / path.parent.name / (path.name + ".crate")
                        if not archive.is_file() or newest > (path / ".cargo-ok").stat().st_mtime:
                            continue
                    if apply:
                        if path.resolve() != path or busy(group, path, activity(root)):
                            continue
                        if measure(path) != (newest, size):
                            continue
                        if not shutil.rmtree.avoids_symlink_attacks:
                            raise SystemExit("Descriptor-safe deletion unavailable")
                        shutil.rmtree(path)
                        time.sleep(0.1)
                except (FileNotFoundError, PermissionError, ValueError):
                    continue
            total -= size
            print("removed" if apply else "candidate", path.relative_to(root), size, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    verify_root(ROOT)
    fd = os.open(ROOT, os.O_DIRECTORY)
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    cleanup(ROOT, args.apply)
