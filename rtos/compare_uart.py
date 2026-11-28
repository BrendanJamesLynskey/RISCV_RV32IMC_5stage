#!/usr/bin/env python3
"""compare_uart.py - compare the UART output of the RTOS demo on two platforms (RTL and QEMU, or RTL and board).

  rtos/compare_uart.py <a.uart> <b.uart>

Lines are "[tag] text" or "~[tag] text". A "~" line carries cycle counts, which differ between platforms (QEMU's
mcycle is virtual nanoseconds, 8 per instruction): it must be present on both, with the same text once the
numbers are masked. Every other line must match exactly. Order is compared inside each tag, not across tags: which
of two tasks prints first depends on timing. Exit 0 on a match.
"""
import re, sys
from collections import defaultdict

def load(path):
    groups = defaultdict(list)
    for ln in open(path, errors="replace").read().splitlines():
        m = re.match(r"^(~?)\[(\w+)\] (.*)$", ln)
        if not m:
            groups["(untagged)"].append(ln); continue
        approx, tag, txt = m.groups()
        if approx:
            txt = re.sub(r"\d+", "#", txt)
        groups[approx + tag].append(txt)
    return groups

a, b = load(sys.argv[1]), load(sys.argv[2])
bad = 0
for tag in sorted(set(a) | set(b)):
    if a.get(tag, []) != b.get(tag, []):
        bad += 1
        print(f"MISMATCH in {tag}:")
        for i in range(max(len(a.get(tag, [])), len(b.get(tag, [])))):
            x = a[tag][i] if i < len(a.get(tag, [])) else "<missing>"
            y = b[tag][i] if i < len(b.get(tag, [])) else "<missing>"
            if x != y:
                print(f"  {i}: {x!r} != {y!r}")
n = sum(len(v) for v in a.values())
print(f"{'MATCH' if not bad else 'DIFFER'}: {n} lines on one side, {sum(len(v) for v in b.values())} on the other, {len(set(a)|set(b))} tags")
sys.exit(1 if bad else 0)
