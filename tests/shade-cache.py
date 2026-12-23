import importlib.util
import os
from pathlib import Path
import sys
import tempfile
import time
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("cleaner", sys.argv[1])
cleaner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cleaner)
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp) / "cache" / "user"
    root.mkdir(parents=True)
    try:
        cleaner.verify_root(root)
    except SystemExit:
        pass
    else:
        raise AssertionError("ordinary directory accepted")
    old = time.time() - 40 * cleaner.DAY
    outside = Path(tmp) / "research"
    outside.mkdir()
    (outside / "o/evidence").mkdir(parents=True)
    os.utime(outside / "o/evidence", (old, old))
    (root / "zig").symlink_to(outside)
    (root / "xdg/aerc").mkdir(parents=True)
    work = root / "cargo/build/ab"
    for name in ("stale", "active", "new", "pressure"):
        path = work / name
        path.mkdir(parents=True)
        if name != "new":
            stamp = old if name != "pressure" else time.time() - 3 * cleaner.DAY
            os.utime(path, (stamp, stamp))
    with patch.object(cleaner, "activity", return_value=(set(), {work / "active/file"})):
        cleaner.cleanup(root, free=lambda: 150 * cleaner.GIB)
        assert (work / "stale").exists()
        cleaner.cleanup(root, True, lambda: 150 * cleaner.GIB)
        assert not (work / "stale").exists() and (work / "pressure").exists()
        cleaner.cleanup(root, True, lambda: 75 * cleaner.GIB)
        assert not (work / "pressure").exists()
        assert (work / "active").exists() and (work / "new").exists()
        assert (root / "xdg/aerc").exists() and (outside / "o/evidence").exists()
        # Budget pressure alone evicts the oldest entry and stops at the limit.
        entries = [root / "npm/_npx" / name for name in ("first", "second")]
        for i, entry in enumerate(entries):
            entry.mkdir(parents=True)
            data = entry / "package"
            data.write_bytes(os.urandom(16384))
            stamp = old + i * cleaner.DAY
            for item in (data, entry):
                os.utime(item, (stamp, stamp))
        budget = cleaner.measure(entries[1])[1] / cleaner.GIB
        assert budget > 0
        with patch.dict(cleaner.GROUPS, npm=(budget, ("npm/_npx/*",))):
            cleaner.cleanup(root, True, lambda: 150 * cleaner.GIB)
        assert not entries[0].exists() and entries[1].exists()

    now = time.time()
    assert cleaner.due(None, now, 150 * cleaner.GIB)
    assert not cleaner.due(now - 2 * cleaner.DAY, now, 150 * cleaner.GIB)
    assert cleaner.due(now - 2 * cleaner.DAY, now, 75 * cleaner.GIB)
    assert cleaner.due(now - 7 * cleaner.DAY, now, 150 * cleaner.GIB)
    with patch.object(cleaner, "cleanup", side_effect=RuntimeError):
        try:
            cleaner.scheduled(root)
        except RuntimeError:
            pass
        assert not (root / ".last-clean").exists()
    with patch.object(cleaner, "cleanup") as clean:
        cleaner.scheduled(root)
        cleaner.scheduled(root)
        clean.assert_called_once_with(root, apply=True)

    protected = {
        "registry": "cargo/registry/cache",
        "general": "go/pkg/mod",
        "models": "models/datasets",
        "python": "python/uv",
        "npm": "npm/_cacache",
    }
    for group, relative in protected.items():
        path = root / relative
        path.mkdir(parents=True)
        (path / "recent").touch()
        blob = path / "old"
        blob.write_bytes(os.urandom(16384))
        os.utime(blob, (old, old))
    totals, candidates = cleaner.inventory(root)
    assert all(totals[group] > 0 for group in protected)
    assert [entry[0] for entry in candidates] == sorted(entry[0] for entry in candidates)
    with patch.object(cleaner, "activity", return_value=({"python3"}, set())), \
            patch.object(cleaner.subprocess, "run") as prune:
        cleaner.cleanup(root, True, lambda: 60 * cleaner.GIB)
        assert sorted(c.args[0][0] for c in prune.call_args_list) == ["npm", "uv"]
    assert all((root / path / "old").exists() for path in protected.values())
    assert cleaner.busy("models", root / "models", (set(), {root / "models/model"}))
    assert not cleaner.busy("models", root / "models", ({"python3"}, set()))
