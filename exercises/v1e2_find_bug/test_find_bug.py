"""Exercise 2: the answer must name every failing check, and name the right file. The truth was measured with
OVERLAY=exercises/v1e2_find_bug/mutant tests/formal/run_subset.sh (see expected.txt for the run's date and result).

pytest exercises/v1e2_find_bug -q                   your answer.py (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v1e2_find_bug   the reference answer (passes)
"""
import importlib.util
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EXPECTED = {"insn_sra_ch0", "insn_srai_ch0", "insn_c_srai_ch0"}


def load():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = importlib.util.spec_from_file_location("answer", ROOT / d / "v1e2_find_bug" / "answer.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def test_failing_checks():
    assert set(load().FAILING_CHECKS) == EXPECTED


def test_where():
    w = load().WHERE
    assert w.startswith("alu.v") and ">>" in w


def test_what_is_written():
    assert len(load().WHAT.split()) >= 5
