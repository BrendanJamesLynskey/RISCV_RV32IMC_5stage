"""pytest exercises/v4e1_sequence -q                  your schedule.py (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v4e1_sequence    the reference solution (passes)
"""
import importlib.util
import os
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = importlib.util.spec_from_file_location("schedule", ROOT / d / "v4e1_sequence" / "schedule.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def test_count_and_ranges():
    s = load().ext_schedule(random.Random(1), 25, 900, False)
    assert len(s) == 25
    assert all(0 <= r["gap"] <= 900 and 2 <= r["width"] <= 5 and r["react"] is False for r in s)


def test_react_on_odd_indices_only():
    s = load().ext_schedule(random.Random(2), 20, 1500, True)
    assert [r["react"] for r in s] == [i % 2 == 1 for i in range(20)]
    assert all(r["gap"] < 120 for r in s if r["react"])
    assert any(r["gap"] >= 120 for r in s if not r["react"])      # the others keep the whole range


def test_one_seed_one_schedule():
    f = load().ext_schedule
    assert f(random.Random(7), 12, 800, True) == f(random.Random(7), 12, 800, True)
    assert f(random.Random(7), 12, 800, True) != f(random.Random(8), 12, 800, True)
