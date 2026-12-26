"""Orchestrate separate test app processes. Only kill the child we just spawned."""
import os
from pathlib import Path
import subprocess
import sys
import time

app, root = map(Path, sys.argv[1:])
assert root.name == "fixtures" and not any(root.iterdir())
assert (app.parent.parent / "Frameworks/isolated.dylib").is_file()
sample = bytes(range(251)) * 21701
(root / "sample.bin").write_bytes(sample)
(root / "other").mkdir()
(root / "other/sample.bin").write_bytes(b"X" + sample[1:])
(root / "output.bin").write_bytes(b"keep-existing-file")


def launch(phase, stop_when=None):
    env = dict(os.environ, PV_MAC_PROBE=str(root), PV_MAC_PHASE=phase)
    started = time.monotonic()
    with subprocess.Popen([app], env=env) as proc:
        try:
            if stop_when:
                while not stop_when():
                    if proc.poll() is not None or time.monotonic() - started > 30:
                        raise AssertionError(f"missed crash point in {phase}, status {proc.returncode}")
                    time.sleep(.025)
                proc.kill()
                assert proc.wait(timeout=5) == -9
            elif proc.wait(timeout=35):
                raise AssertionError(f"{phase} returned {proc.returncode}")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    print("PASS", phase, round(time.monotonic() - started, 2), "s", flush=True)


def count(file):
    path = root / file
    return int(path.read_text()) if path.exists() else 0


launch("qr")
launch("stage")
assert count("sends") == 0
launch("upload")
assert count("sends") == 1 and (root / "remote.bin").read_bytes() == sample
(root / "block-second").touch()
launch("interrupt", lambda: (root / "blocked").exists())
assert (root / "output.bin").read_bytes() == b"keep-existing-file"
assert count("first-offset") == 0 and count("blocked") == 2 << 20
(root / "block-second").unlink()
(root / "first-offset").unlink()
launch("download")
assert count("first-offset") == 2 << 20 and (root / "output.bin").read_bytes() == sample
(root / "lose-receipt").touch()
launch("unconfirmed", lambda: count("sends") == 2)
launch("reconcile")
assert (root / "done").exists() and count("sends") == 2
print("PASS: 7 launches, 2 SIGKILLs, 2 MiB checkpoint, exact", len(sample), "bytes, no duplicate send")
