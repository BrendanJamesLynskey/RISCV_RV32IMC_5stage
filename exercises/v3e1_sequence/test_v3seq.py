"""pytest exercises/v3e1_sequence -q                  your seq.py (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v3e1_sequence    the reference solution (passes)

The test runs your body() against a sequencer that only records the items, so it needs no simulator.
"""
import asyncio
import importlib.util
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = importlib.util.spec_from_file_location("seq_under_test", ROOT / d / "v3e1_sequence" / "seq.py")
    m = importlib.util.module_from_spec(spec)
    sys.path.insert(0, str(ROOT / d / "v3e1_sequence"))
    spec.loader.exec_module(m)
    return m


def record(cls, sets=4, n=5):
    items = []

    class Rec(cls):
        async def start_item(self, item):
            items.append(item)

        async def finish_item(self, item):
            return None

    asyncio.run(Rec("rec", dict(seed=1, sets=sets, n=n)).body())
    return items


def test_pattern():
    items = record(load().PingPongSeq, n=5)
    assert len(items) == 20, "four accesses per round"
    sets, tags = 4, set()
    for r in range(5):
        a, b, c, a2 = items[4 * r: 4 * r + 4]
        assert [a.kind, b.kind, c.kind, a2.kind] == ["ST", "LD", "LD", "LD"]
        assert a.addr == a2.addr
        lines = [x.addr // 16 for x in (a, b, c)]
        assert len(set(lines)) == 3, "three different lines"
        assert len({ln % sets for ln in lines}) == 1 and lines[0] % sets == 0, "all in set 0"
        assert all(x.width == 2 and x.gap == 0 and x.addr % 16 == 0 for x in (a, b, c, a2))
        tags |= {ln // sets for ln in lines}
    assert len(tags) == 3
