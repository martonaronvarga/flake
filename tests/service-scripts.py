"""No network or real mail, cloud state or credentials are used by these tests."""
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time

sync, mirror = map(lambda arg: Path(arg).resolve(), sys.argv[1:])
bash = shutil.which("bash")
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    env = dict(PATH=f"{tmp}:{os.environ['PATH']}", HOME=tmp, TMPDIR=tmp,
               XDG_STATE_HOME=tmp, LC_ALL="C")
    def stub(name, script):
        path = root / name
        path.write_text(f"#!{bash}\nset -eu\n{script}\n")
        path.chmod(0o700)

    def invoke(*args, ok=True):
        result = subprocess.run([bash, *args], env=env, cwd=tmp, timeout=10,
                                capture_output=True, text=True)
        assert (result.returncode == 0) == ok, result.stderr

    stub("ssh", """
case "$*" in
  *"for candidate"*) echo /var/lib/gloam-a1-retry/terraform.tfstate ;;
  *) cat "$HOME/input" ;;
esac""")
    destination = root / "mirror"
    source = root / "input"
    valid = '{"lineage":"test","serial":5,"resources":[]}'
    source.write_text(valid)
    invoke(mirror, "fixture", destination)
    for invalid in ("{}", valid.replace("5", "4"), valid.replace("test", "other")):
        source.write_text(invalid)
        invoke(mirror, "fixture", destination, ok=False)
    updated = valid.replace("5", "6")
    source.write_text(updated)
    stub("mv", "exit 1")
    invoke(mirror, "fixture", destination, ok=False)
    assert (destination / "current/terraform.tfstate").read_text() == valid
    (root / "mv").unlink()
    invoke(mirror, "fixture", destination)
    assert (destination / "current/terraform.tfstate").read_text() == updated
    # A legacy interrupted rotation must be recovered even when SSH is down.
    (destination / "current").rename(destination / "current.old")
    stub("ssh", "exit 0")
    invoke(mirror, "fixture", destination, ok=False)
    assert (destination / "current/terraform.tfstate").read_text() == updated
    assert not list(destination.glob(".pull.??????"))

    stub("notmuch", 'touch "$HOME/indexed"')
    stub("mbsync", 'echo sync >> "$HOME/calls"; echo "LOGIN failed"; exit 1')
    invoke(sync, "work", "fast", ok=False)
    invoke(sync, "work", "slow", "--scheduled")
    assert (root / "calls").read_text() == "sync\n"
    assert not (root / "indexed").exists()
    stub("mbsync", 'touch "$HOME/started"; exec sleep 30')
    proc = subprocess.Popen([bash, sync, "personal"], cwd=tmp, env=env, start_new_session=True)
    try:
        for _ in range(100):
            if (root / "started").exists():
                break
            time.sleep(0.02)
        assert (root / "started").exists()
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGTERM)
        proc.wait(timeout=5)
    assert not (root / "indexed").exists()
    stub("mbsync", "exit 0")
    invoke(sync, "personal")
    invoke(sync, "work")
    assert (root / "indexed").exists()
    assert not (root / "mail-sync/work.retry").exists()
