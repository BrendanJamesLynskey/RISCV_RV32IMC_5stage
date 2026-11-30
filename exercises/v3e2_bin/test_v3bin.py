"""pytest exercises/v3e2_bin -q                  your bins.py (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v3e2_bin    the reference solution (passes)
"""
import importlib.util
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = importlib.util.spec_from_file_location("bins", ROOT / d / "v3e2_bin" / "bins.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def test_pairs():
    f = load().count_store_load_pairs
    assert f([]) == 0
    assert f([("ST", 0x100), ("LD", 0x100)]) == 1
    assert f([("ST", 0x100), ("LD", 0x103)]) == 1          # same word, another byte
    assert f([("ST", 0x100), ("LD", 0x104)]) == 0          # the next word
    assert f([("LD", 0x100), ("LD", 0x100)]) == 0
    assert f([("ST", 0x100), ("ST", 0x200), ("LD", 0x100)]) == 0
    assert f([("ST", 0x100), ("LD", 0x100), ("LD", 0x100)]) == 1
    assert f([("ST", 0x10), ("LD", 0x10), ("ST", 0x20), ("LD", 0x22), ("LD", 0x20)]) == 2
