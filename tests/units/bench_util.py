"""Shared helpers for the unit benches: vectors from Hypothesis, and a small coverage model.

Hypothesis cannot await inside a cocotb test, so the benches draw their vectors first. `draw` runs a
Hypothesis test whose body only records the example, so the stimulus is Hypothesis's (its integer
boundary bias, its shrinking-free generation, a fixed seed) and the simulator is driven afterwards.
"""
import json
import os

from hypothesis import HealthCheck, Phase, given, seed as hseed, settings, strategies as st

M32 = 0xFFFF_FFFF

# Operand values that break implementations: zero, one, all ones, the signed extremes, the sign bit.
EDGE32 = [0, 1, 2, 3, 0x7FFF_FFFF, 0x8000_0000, 0x8000_0001, 0xFFFF_FFFF, 0xFFFF_FFFE, 0x0000_FFFF,
          0xFFFF_0000, 0x5555_5555, 0xAAAA_AAAA, 0x0000_001F, 0x0000_0020]


def u32():
    """A 32-bit operand: half the time an edge value, half the time uniform."""
    return st.one_of(st.sampled_from(EDGE32), st.integers(0, M32))


def draw(strategy, n, seed=1):
    """n examples of `strategy`, from Hypothesis, reproducible from `seed`."""
    out = []

    @settings(max_examples=n, database=None, phases=[Phase.generate], deadline=None,
              suppress_health_check=list(HealthCheck))
    @hseed(seed)
    @given(strategy)
    def collect(x):
        out.append(x)

    collect()
    return out


def sgn(x, bits=32):
    x &= (1 << bits) - 1
    return x - (1 << bits) if x >> (bits - 1) else x


class Cover:
    """Functional coverage: named bin sets, each a list of bins that must be hit.

    A test declares its bins up front, calls `hit(set, bin)` while it checks, and `close()` at the end
    asserts that every declared bin was hit and writes the table to build/cov_<unit>.json.
    """

    def __init__(self, unit):
        self.unit = unit
        self.bins = {}
        self.hits = {}

    def declare(self, name, bins):
        self.bins[name] = list(bins)
        self.hits.setdefault(name, {})
        for b in bins:
            self.hits[name].setdefault(b, 0)

    def hit(self, name, b):
        self.hits[name][b] = self.hits[name].get(b, 0) + 1

    def holes(self):
        return {n: [b for b in bs if not self.hits[n].get(b)] for n, bs in self.bins.items()
                if any(not self.hits[n].get(b) for b in bs)}

    def summary(self):
        tot = sum(len(b) for b in self.bins.values())
        got = sum(1 for n, bs in self.bins.items() for b in bs if self.hits[n].get(b))
        return got, tot

    def close(self, require=True):
        out = os.environ.get("UNIT_COV_DIR")
        if out:
            os.makedirs(out, exist_ok=True)
            with open(os.path.join(out, f"cov_{self.unit}.json"), "w") as f:
                json.dump({"unit": self.unit, "bins": self.bins,
                           "hits": {n: {str(k): v for k, v in h.items()} for n, h in self.hits.items()}},
                          f, indent=1)
        got, tot = self.summary()
        print(f"COVERAGE {self.unit}: {got}/{tot} bins")
        if require:
            assert not self.holes(), f"coverage holes: {self.holes()}"
