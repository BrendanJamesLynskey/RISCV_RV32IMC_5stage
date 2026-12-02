#!/usr/bin/env python3
"""path_families.py — group OpenSTA's endpoint slack report (report_checks -format end) by register.

Usage: path_families.py endpoints.rpt period [rows]
Each register's bits are one family (u_dsp.acc[0..39] -> u_dsp.acc). For each family: the worst setup slack, the
clock rate the design would reach if that family were the only limit (1 / (period - slack)), and how many of its
endpoints fail. Sorted worst first; only the core clock's group is counted (not reset recovery)."""
import collections
import re
import sys


def families(path):
    group, fam = None, collections.defaultdict(list)
    for line in open(path):
        if line.startswith("max_delay/setup group"):
            group = line.split()[-1]
            continue
        if group != "core_clock":
            continue
        m = re.match(r"(\S+)\s+\(\S+\)\s+\S+\s+\S+\s+(-?[\d.]+)", line)
        if not m:
            continue
        name = re.sub(r"\$_.*", "", m.group(1))          # pc_wb[3]$_DFFE_PN0P_/D -> pc_wb[3]
        name = re.sub(r"/\w+$", "", name)                # an output port's pin
        name = re.sub(r"\[\d+\]", "", name)              # bits of one register
        fam[name].append(float(m.group(2)))
    return fam


def main():
    path, period = sys.argv[1], float(sys.argv[2])
    rows = int(sys.argv[3]) if len(sys.argv) > 3 else 20
    unit, scale = ("ps", 1e6) if period > 100 else ("ns", 1e3)
    fam = families(path)
    print(f"{'worst slack':>12} {'alone':>9}  failing/endpoints  family      (period {period:g} {unit})")
    for worst, name, n, bad in sorted((min(v), k, len(v), sum(s < 0 for s in v)) for k, v in fam.items())[:rows]:
        print(f"{worst:9.3f} {unit} {scale / (period - min(0.0, worst)):6.0f} MHz  {bad:6d}/{n:<6d}       {name}")


if __name__ == "__main__":
    main()
