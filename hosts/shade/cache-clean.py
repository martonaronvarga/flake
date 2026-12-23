"""Shade cache maintenance. Reporting is the default, --apply enables eviction."""
import argparse
from contextlib import ExitStack
import fcntl
import os
from pathlib import Path
import shutil
import stat
import subprocess
import time
import tempfile

ROOT = Path("/persist/cache/usu")
GIB = 1024**3
DAY = 86400
# Only software-owned leaves. In particular never traverse all of XDG_CACHE_HOME.
# Units are evicted oldest-first, keeping recent and busy ones even over budget.
GROUPS = {
    "cargo": (40, ("cargo/build/*/*", "cargo/bench/*")),
    "registry": (5, ("cargo/registry/src/*/*",)),
    "zig": (3, ("zig/o/*", "zig/z", "zig/h")),
    "python": (5, ("python/pip/http-v2/*", "python/pip/wheels/*/*/*/*")),
    "npm": (3, ("npm/_npx/*",)),
    "general": (12, ("go/build/??", "ccache", "xdg/mozilla/firefox/*/cache2",
                     "xdg/mesa_shader_cache", "xdg/fontconfig", "xdg/matplotlib")),
    "models": (30, ("models/hub/models--*", "models/xet")),
}
# Count these towards the budget, but never rmtree package archives, shared
# module sources or datasets. Only the cache owner can validate its own index.
MANAGED = {
    "registry": ("cargo/registry/cache", "cargo/registry/index"),
    "general": ("go/pkg/mod",),
    "models": ("models/datasets",),
    "python": ("python/uv",),
    "npm": ("npm/_cacache",),
}
PRUNE = {
    "python": lambda path: ["uv", "cache", "prune", "--cache-dir", str(path)],
    "npm": lambda path: ["npm", "cache", "verify", "--offline", "--cache", str(path.parent)],
}
TOOLS = {
    "cargo": {"cargo", "rustc", "rustdoc", "rust-analyzer", "cargo-clippy"},
    "zig": {"zig", "zls"}, "python": {"pip", "pip3", "uv"},
    "npm": {"npm", "npx", "node", "codex"},
    "general": {"firefox", ".firefox-wrappe", "go", "ccache", "cmake"},
    "models": {"hf", "huggingface-cli", "ollama"},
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


def entries(root, group, patterns, *, managed=False):
    for pattern in patterns:
        for path in root.glob(pattern):
            try:
                if not path.is_dir() or path.resolve() != path:
                    continue
                info = path.stat()
                if info.st_dev != root.stat().st_dev or info.st_ino == 256:
                    continue
                if group == "registry" and not managed:
                    archive = root / "cargo/registry/cache" / path.parent.name / (path.name + ".crate")
                    if not (path / ".cargo-ok").is_file() or not archive.is_file():
                        continue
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


def inventory(root):
    totals, candidates = {}, []
    for group, (budget, patterns) in GROUPS.items():
        total = 0
        for managed, globs in [(False, patterns), (True, MANAGED.get(group, ()))]:
            for newest, size, path in entries(root, group, globs, managed=managed):
                total += size
                if not managed or group in PRUNE:
                    candidates.append((newest, path, group, size, managed))
        totals[group] = total
        print(f"{group} {total / GIB:.2f} GiB / {budget} GiB", flush=True)
    return totals, sorted(candidates)


def evict(root, path, group, newest, size, managed):
    with ExitStack() as stack:
        if path.resolve() != path or path.stat().st_dev != root.stat().st_dev:
            return None
        if group == "registry":
            if not registry_locked(stack):
                return None
            archive = root / "cargo/registry/cache" / path.parent.name / (path.name + ".crate")
            if not archive.is_file() or newest > (path / ".cargo-ok").stat().st_mtime:
                return None
        if managed:
            subprocess.run(PRUNE[group](path), check=True, cwd=root)
            return size - measure(path)[1]
        # Only re-walk deletion candidates. A writer may have changed a deep
        # file without touching the parent directory's timestamp.
        if measure(path) != (newest, size):
            return None
        if not shutil.rmtree.avoids_symlink_attacks:
            raise SystemExit("Descriptor-safe deletion unavailable")
        shutil.rmtree(path)
        return size


def cleanup(root, apply=False, free=None):
    if free is None:
        free = lambda: shutil.disk_usage(root).free
    pressure = free() < 80 * GIB
    now = time.time()
    totals, candidates = inventory(root)
    refresh = 0
    active = None
    for newest, path, group, size, managed in candidates:
        pressure = pressure and free() < 120 * GIB
        age = (now - newest) / DAY
        over = totals[group] > GROUPS[group][0] * GIB
        # Native pruning only discards unreferenced data, even in a mixed-age store.
        if not managed and age < 1:
            continue
        if not (pressure or over or (group == "cargo" and age >= 30)):
            continue
        if active is None or time.monotonic() >= refresh:
            active = activity(root)
            refresh = time.monotonic() + 1
        if busy(group, path, active):
            continue
        if apply:
            try:
                freed = evict(root, path, group, newest, size, managed)
            except (FileNotFoundError, PermissionError, ValueError) as error:
                print(f"skipped {path}: {error}", flush=True)
                continue
            if freed is None:
                continue
            totals[group] -= freed
            print("pruned" if managed else "removed", path.relative_to(root), freed, flush=True)
            time.sleep(0.1)
        else:
            if not managed:
                totals[group] -= size
            print("native prune" if managed else "candidate", path.relative_to(root), size, flush=True)


def due(last, now, available):
    interval = DAY if available < 80 * GIB else 7 * DAY
    return last is None or now < last or now - last >= interval


def scheduled(root):
    stamp = root / ".last-clean"
    last = stamp.lstat().st_mtime if stamp.exists() else None
    if due(last, time.time(), shutil.disk_usage(root).free):
        cleanup(root, apply=True)
        with tempfile.NamedTemporaryFile(dir=root, delete=False) as marker:
            Path(marker.name).replace(stamp)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--apply", action="store_true")
    mode.add_argument("--scheduled", action="store_true")
    args = parser.parse_args()
    verify_root(ROOT)
    fd = os.open(ROOT, os.O_DIRECTORY)
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    if args.scheduled:
        scheduled(ROOT)
    else:
        cleanup(ROOT, args.apply)
