#!/usr/bin/env python3
"""Cut a real conditional-branch stream out of an ISA test's commit log
(tests/isa/build/<test>.trace, the log the Spike lockstep compares) and write
site/data/bp_stream.json: one [pc, taken] pair per retired conditional branch.
Run tests/isa/run_isa.sh first. build.py reads the JSON; the page replays it
through a model of the five BP_KIND predictors (rtl/core/branch_predictor.v)."""
import json, os, re, sys
SITE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(SITE)
TEST, LIMIT = "directed-dsp_agu", 1500


def main():
    log = os.path.join(ROOT, "tests/isa/build", TEST + ".trace")
    pcs, ws = [], []
    for ln in open(log):
        m = re.match(r"core\s+0: \d 0x([0-9a-f]+) \(0x([0-9a-f]+)\)", ln)
        if m:
            pcs.append(int(m[1], 16)); ws.append(int(m[2], 16))
    out = []
    for i in range(len(pcs) - 1):
        w = ws[i]
        full = (w & 3) == 3
        br = (full and (w & 0x7F) == 0x63) or ((w & 3) == 1 and (w >> 13) in (6, 7))
        if br:
            out.append([pcs[i] & 0xFFFF, int(pcs[i + 1] != pcs[i] + (4 if full else 2))])
        if len(out) == LIMIT:
            break
    with open(os.path.join(SITE, "data", "bp_stream.json"), "w") as f:
        json.dump({"test": TEST, "source": f"tests/isa/build/{TEST}.trace", "branches": out}, f, separators=(",", ":"))
    print(len(out), "branches,", sum(t for _, t in out), "taken")


if __name__ == "__main__":
    main()
