#!/usr/bin/env python3
"""Tabulate the Decaps cycles of run_ct.sh's cases.

Usage: ct_report.py <tag> <build dir> <name:byte:xor> ...

Reads <build>/ct_<tag>_<name>.marks (marker 0 and 1 bracket the Decaps), prints
a table and writes <build>/ct_<tag>.json. Exits 1 if the cycle counts of the
cases are not all equal, so a constant-time build passes and a leaky one fails;
CT_EXPECT=leaky (the leaky builds) inverts that: it exits 1 if they are equal.
"""
import json
import os
import sys


def main():
    tag, build, cases = sys.argv[1], sys.argv[2], sys.argv[3:]
    rows = []
    for c in cases:
        name, pos, xr = c.split(":")
        marks = {}
        with open(os.path.join(build, f"ct_{tag}_{name}.marks")) as f:
            for line in f:
                if line.strip():
                    n, cyc = map(int, line.split())
                    marks.setdefault(n, cyc)
        rows.append({"case": name, "byte": int(pos), "xor": int(xr, 0), "cycles": marks[1] - marks[0]})
    base = rows[0]["cycles"]
    print(f"ML-KEM-512 Decaps, build {tag}: cycles per case (cold start)")
    print(f"{'case':<10}{'byte':>6}{'xor':>6}{'cycles':>12}{'vs valid':>10}")
    for r in rows:
        print(f"{r['case']:<10}{r['byte']:>6}{r['xor']:>#6x}{r['cycles']:>12,}{r['cycles'] - base:>+10}")
    distinct = sorted({r["cycles"] for r in rows})
    print(f"distinct cycle counts: {len(distinct)}; spread {distinct[-1] - distinct[0]} cycles")
    with open(os.path.join(build, f"ct_{tag}.json"), "w") as f:
        json.dump({"build": tag, "rows": rows}, f, indent=1)
    equal = len(distinct) == 1
    sys.exit(0 if equal != (os.environ.get("CT_EXPECT") == "leaky") else 1)


if __name__ == "__main__":
    main()
