"""pytest exercises/v4e3_hazard -q                  your hazard.py (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v4e3_hazard    the reference solution (passes)
"""
import importlib.util
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = importlib.util.spec_from_file_location("hazard", ROOT / d / "v4e3_hazard" / "hazard.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m.hazard


def i(cls, rd=0, rs1=0, rs2=0):
    return {"cls": cls, "rd": rd, "rs1": rs1, "rs2": rs2}


def test_none_and_x0():
    h = load()
    assert h(i("alu", 5, 6, 7), None, None) == "none"
    assert h(i("alu", 5, 0, 0), i("alu", 0, 1, 2), None) == "none"          # x0 is no dependency
    assert h(i("alu", 5, 6, 7), i("alu", 9, 1, 2), i("alu", 10, 1, 2)) == "none"


def test_distance_one_kinds():
    h = load()
    assert h(i("alu", 5, 6, 7), i("alu", 7, 1, 2), None) == "raw1"
    assert h(i("alu", 5, 6, 7), i("load", 6, 1, 0), None) == "loaduse"
    assert h(i("store", 0, 6, 7), i("mul", 7, 1, 2), None) == "muluse"
    assert h(i("alu", 5, 6, 7), i("div", 6, 1, 2), None) == "muluse"
    assert h(i("alu", 5, 6, 7), i("csr", 6, 1, 0), None) == "csruse"


def test_distance_two_and_priority():
    h = load()
    assert h(i("alu", 5, 6, 7), i("alu", 9, 1, 2), i("alu", 7, 1, 2)) == "raw2"
    assert h(i("alu", 5, 6, 7), i("alu", 6, 1, 2), i("alu", 7, 1, 2)) == "raw1"   # h1 first
    assert h(i("alu", 5, 6, 7), i("load", 6, 1, 0), i("load", 7, 1, 0)) == "loaduse"
