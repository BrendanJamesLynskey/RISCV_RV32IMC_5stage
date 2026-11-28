"""Exercise 3 of doc/verification/01-formal.md: make the property pass k-induction (sby prove, smtbmc yices, depth 2).

pytest exercises/v1e3_induction -q                  your hs_hold.sv (the stub fails: the induction step does not hold)
COURSE_SOLUTIONS=1 pytest exercises/v1e3_induction  the reference solution (passes)
"""
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SBY = """[options]
mode prove
depth 2

[engines]
smtbmc yices

[script]
read -formal -sv hs_hold.sv
prep -top hs_hold

[files]
{f}
"""


def test_property_is_inductive():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    f = ROOT / d / "v1e3_induction" / "hs_hold.sv"
    w = Path(tempfile.mkdtemp(prefix="v1e3_"))
    (w / "t.sby").write_text(SBY.format(f=f))
    env = {**os.environ, "PATH": os.path.expanduser("~/.local/opt/oss-cad-suite/bin") + ":" + os.environ["PATH"]}
    r = subprocess.run(["sby", "-f", "t.sby"], cwd=w, capture_output=True, text=True, env=env)
    log = (w / "t" / "logfile.txt").read_text() if (w / "t" / "logfile.txt").exists() else r.stdout
    assert r.returncode == 0, "sby: " + log.strip().splitlines()[-1] + f"  (log: {w}/t/logfile.txt)"
    shutil.rmtree(w)
