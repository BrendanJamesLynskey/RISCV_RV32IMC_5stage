"""pytest exercises/v3e3_check -q                  your check.py (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v3e3_check    the reference solution (passes)
"""
import importlib.util
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = importlib.util.spec_from_file_location("check", ROOT / d / "v3e3_check" / "check.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def kinds(errs):
    return [e.split()[0] for e in errs]


def test_good_fill():
    assert load().fill_errors(0x1000_0010, [0x1000_0010, 0x1000_0014, 0x1000_0018, 0x1000_001C]) == []


def test_short_and_long():
    f = load().fill_errors
    assert kinds(f(0x40, [0x40, 0x44, 0x48])) == ["short"]
    assert kinds(f(0x40, [0x40, 0x44, 0x48, 0x4C, 0x50])) == ["long"]
    assert kinds(f(0x40, [])) == ["short"]


def test_wrong_words():
    f = load().fill_errors
    assert kinds(f(0x40, [0x44, 0x40, 0x48, 0x4C])) == ["wrong", "wrong"]      # swapped first two
    assert kinds(f(0x40, [0x40, 0x44, 0x48, 0x8C])) == ["wrong"]
    assert kinds(f(0x40, [0x80, 0x84, 0x88, 0x8C])) == ["wrong"] * 4
