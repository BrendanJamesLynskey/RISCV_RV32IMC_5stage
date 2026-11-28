#!/usr/bin/env python3
"""Forwarding source x consumer operand x what else the hazard unit did in that
cycle, counted over every +pipe= trace the ISA suite writes
(tests/isa/build/*.pipe, run tests/isa/run_isa.sh first). Writes
site/data/coverage.json. Zero cells are kept: they are the gaps in the tests."""
import glob, json, os, sys
SITE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(SITE)
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import pipeview

COLS = ["no other cause", "load-use", "mul-use", "csr-use", "mispredict", "I-cache miss", "D-cache miss", "divide busy"]
FWD = {1: "MEM", 2: "WB"}


def col(c):
    if c.imem_stall: return 5
    if c.dmem_stall: return 6
    if c.load_use and not c.mem_stall: return 1
    if c.mul_use and not c.mem_stall: return 2
    if c.csr_use and not c.mem_stall: return 3
    if c.mispredict: return 4
    if c.muldiv_busy: return 7
    return 0


def main():
    rows = {(s, r): [0] * len(COLS) for s in FWD.values() for r in ("rs1", "rs2")}
    files = sorted(glob.glob(os.path.join(ROOT, "tests/isa/build/*.pipe")))
    for f in files:
        for c in pipeview.read_pipe(f):
            if not c.valid_ex:
                continue
            for r, v in (("rs1", c.fwd_rs1), ("rs2", c.fwd_rs2)):
                if v in FWD:
                    rows[(FWD[v], r)][col(c)] += 1
    out = {"cols": COLS, "files": len(files), "rows": [{"src": s, "operand": r, "n": v} for (s, r), v in rows.items()]}
    json.dump(out, open(os.path.join(SITE, "data", "coverage.json"), "w"), separators=(",", ":"))
    for r in out["rows"]:
        print(r)


if __name__ == "__main__":
    main()
