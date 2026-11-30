#!/usr/bin/env python3
"""Merge the per-run coverage counters of the UVM bench and list the holes.

Usage: cov_merge.py <dir with *.cov> > coverage_report.md

Each run writes "<bin> <count>" lines (the mirrored counters of tests/uvm/env/brv32p_cov.svh; xsim's own coverage database
cannot be merged on the Basic licence). Every bin appears in every file, so a bin missing from the merge is an error.
"""
import sys
from collections import defaultdict
from pathlib import Path


def group(name):
    p = name.split(".")
    if p[0] == "instr":
        return "instr (class x hazard)"
    if p[0] == "irq":
        if len(p) >= 3 and p[2] == "after":
            return "irq: cause x instruction retired just before"
        if len(p) >= 3 and p[2] == "resume":
            return "irq: cause x instruction that resumed"
        return "irq: situations"
    return "mem: wait-state profile"


def main():
    d = Path(sys.argv[1])
    files = sorted(d.glob("*.cov"))
    total = defaultdict(int)
    by_test = defaultdict(lambda: defaultdict(int))
    for f in files:
        test = f.name.rsplit("_s", 1)[0]
        for line in f.read_text().splitlines():
            k, v = line.rsplit(" ", 1)
            total[k] += int(v)
            by_test[test][k] += int(v)
    if not files:
        print("no coverage files")
        return 1
    groups = defaultdict(list)
    for k in total:
        groups[group(k)].append(k)
    print(f"# Coverage merged over {len(files)} runs\n")
    print("| Bin set | Bins | Hit | Holes |\n|---|---|---|---|")
    tb = th = 0
    for g in sorted(groups):
        bins = groups[g]
        hit = sum(1 for b in bins if total[b])
        tb += len(bins); th += hit
        print(f"| {g} | {len(bins)} | {hit} | {len(bins) - hit} |")
    print(f"| **all** | {tb} | {th} | {tb - th} |\n")
    print("Hits per test (bins with a non-zero count):\n")
    print("| Test | Bins hit |\n|---|---|")
    for t in sorted(by_test):
        print(f"| {t} | {sum(1 for v in by_test[t].values() if v)} |")
    holes = sorted(k for k in total if not total[k])
    print(f"\n## Holes ({len(holes)})\n")
    for h in holes:
        print(f"- `{h}`")
    return 0


if __name__ == "__main__":
    sys.exit(main())
