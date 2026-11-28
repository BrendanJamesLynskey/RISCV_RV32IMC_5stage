"""pytest exercises/v2e2_bin -q                  your bins.py (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v2e2_bin    the reference solution (passes)
"""
import importlib.util
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = importlib.util.spec_from_file_location("bins", ROOT / d / "v2e2_bin" / "bins.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def test_named_corners():
    c = load().corner
    assert [c(0), c(1), c(0xFFFFFFFF), c(0x7FFFFFFF), c(0x80000000)] == ["zero", "one", "all_ones", "int_max", "int_min"]


def test_pow2_and_other():
    c = load().corner
    assert all(c(1 << k) == "pow2" for k in range(1, 31))
    assert c(3) == "other" and c(0x12345678) == "other" and c(0xC0000000) == "other"
