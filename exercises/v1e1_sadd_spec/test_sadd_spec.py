"""Exercise 1 of doc/verification/01-formal.md: the riscv-formal spec of sadd, checked against the core.

pytest exercises/v1e1_sadd_spec -q                  your insn_sadd.v (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v1e1_sadd_spec  the reference solution (passes)
"""
import os
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_sadd_spec_matches_core():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = ROOT / d / "v1e1_sadd_spec" / "insn_sadd.v"
    r = subprocess.run([str(ROOT / "tests/formal/run_spec_check.sh"), str(spec), "rvfi_insn_sadd", "12"],
                       capture_output=True, text=True, env={**os.environ, "PATH": os.path.expanduser("~/.local/opt/oss-cad-suite/bin") + ":" + os.environ["PATH"]})
    assert r.returncode == 0, r.stdout + r.stderr
