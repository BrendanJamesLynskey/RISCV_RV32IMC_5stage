"""cocotb entry points for the D-cache pyuvm environment. Each test is one UVM test run (one sequence, one memory
timing, one hold pattern); the last test asks the merged coverage to be closed.

REQ-MEM-3, "the data cache returns correct data under load, including eviction": eviction_under_load runs the
eviction storm against slow memory, with the core holding MEM, and the scoreboard checks every load against the flat model."""
import cocotb

import dcache_env
from dcache_env import run_dcache_test

SETS = int(__import__("os").environ.get("DC_SETS", "4"))
BASE_CFG = dict(sets=SETS, seed=1, n=400, rd_lat=(1, 3), wr_lat=(1, 3), hold_prob=0.0)
MERGED = {}


def merge_cov(res):
    for g, h in res["hits"].items():
        for b, n in h.items():
            MERGED.setdefault(g, {}).setdefault(b, 0)
            MERGED[g][b] += n


async def go(dut, **kw):
    cfg = dict(BASE_CFG, **kw)
    res = await run_dcache_test(dut, cfg)
    dut._log.info(f"{cfg['seq']} seed {cfg['seed']}: {res['n']}")
    merge_cov(res)
    assert not res["errors"], "scoreboard errors:\n  " + "\n  ".join(res["errors"])
    return res


@cocotb.test()
async def random_mix_fast_memory(dut):
    await go(dut, seq="RandomMixSeq", seed=11, rd_lat=(1, 1), wr_lat=(1, 1))


@cocotb.test()
async def random_mix_slow_memory(dut):
    await go(dut, seq="RandomMixSeq", seed=12, rd_lat=(2, 9), wr_lat=(2, 12))


@cocotb.test()
async def eviction_under_load(dut):
    """REQ-MEM-3: eviction storm, slow memory, the core holding MEM at random."""
    res = await go(dut, seq="EvictionStormSeq", seed=13, n=600, rd_lat=(2, 8), wr_lat=(3, 14), hold_prob=0.3)
    assert res["n"]["evictions"] >= 100, f"only {res['n']['evictions']} evictions: the test did not load the cache"


@cocotb.test()
async def eviction_back_to_back_fast(dut):
    res = await go(dut, seq="EvictionStormSeq", seed=14, n=600, rd_lat=(1, 1), wr_lat=(1, 1))
    assert res["n"]["evictions"] >= 100


@cocotb.test()
async def peripheral_bypass(dut):
    res = await go(dut, seq="BypassSeq", seed=15, n=500, rd_lat=(1, 4), wr_lat=(1, 5), hold_prob=0.25)
    assert res["n"]["periph_loads"] > 50 and res["n"]["periph_stores"] > 30


@cocotb.test()
async def store_then_load(dut):
    await go(dut, seq="StoreLoadSeq", seed=16, n=400, rd_lat=(1, 6), wr_lat=(1, 9), hold_prob=0.1)


@cocotb.test()
async def firmware_area(dut):
    await go(dut, seq="FirmwareAreaSeq", seed=17, n=200)


def _regression(seed):
    async def t(dut):
        await go(dut, seq="RegressionSeq", seed=seed, n=400, rd_lat=(1, 7), wr_lat=(1, 10), hold_prob=0.2)
    t.__doc__ = f"The virtual sequence (all the others, in a random order), seed {seed}. One UVM run per cocotb test: the tasks of a finished run keep driving the pins."
    t.__name__ = t.__qualname__ = f"regression_virtual_sequence_{seed}"
    return t


for _seed in (21, 22, 23):
    globals()[f"regression_virtual_sequence_{_seed}"] = cocotb.test()(_regression(_seed))


@cocotb.test()
async def coverage_closed(dut):
    """The merged functional coverage of the tests above has no hole."""
    tot = sum(len(h) for h in MERGED.values())
    holes = {g: [b for b, n in h.items() if n == 0] for g, h in MERGED.items() if any(n == 0 for n in h.values())}
    got = tot - sum(len(v) for v in holes.values())
    dut._log.info(f"COVERAGE dcache: {got}/{tot} bins")
    import json, os
    d = os.environ.get("UNIT_COV_DIR")
    if d:
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, f"cov_dcache_sets{SETS}.json"), "w") as f:
            json.dump(MERGED, f, indent=1)
    assert not holes, f"coverage holes: {holes}"
