#!/usr/bin/env python3
"""Dynamic instruction mix of a benchmark's timed window, from a Spike commit log.

Usage: insn_mix.py <spike.log> [start_mark] [end_mark]      (default 0 and 1)

Counts the instructions retired between BENCH_MARK(start) and BENCH_MARK(end)
("slti zero, zero, n", tests/bench/bench.h) by class: calls (JAL/C.JAL with
rd = ra, JALR/C.JALR with rd = ra), returns (JALR/C.JR x0, 0(ra)), other jumps,
conditional branches, loads, stores, multiplies, divides and the rest. A jump
that is mispredicted costs three bubbles. Before the BTB learned jumps and the
return-address stack predicted returns (doc/branch_prediction.md), every jump
was mispredicted, so the jump total times three was what jumps cost and equalled
the testbench's +stats= count of jumps redirected in EX; now that count is the
mispredicted ones only.
"""
import re
import sys

LINE = re.compile(r"core\s+0:\s+\d+\s+0x[0-9a-f]+\s+\(0x([0-9a-f]+)\)")


def classify(i):
    if i & 3 != 3:                                   # 16-bit
        q, f3 = i & 3, (i >> 13) & 7
        rd, rs2 = (i >> 7) & 31, (i >> 2) & 31
        if q == 1:
            if f3 == 1:
                return "call"                        # c.jal (RV32)
            if f3 == 5:
                return "jump"                        # c.j
            if f3 in (6, 7):
                return "branch"
        elif q == 2:
            if f3 == 4 and rs2 == 0 and rd != 0:
                if (i >> 12) & 1:
                    return "call"                    # c.jalr
                return "return" if rd == 1 else "jump"   # c.jr
            if f3 == 2:
                return "load"
            if f3 == 6:
                return "store"
        elif q == 0:
            if f3 == 2:
                return "load"
            if f3 == 6:
                return "store"
        return "other"
    op, rd, rs1 = i & 0x7f, (i >> 7) & 31, (i >> 15) & 31
    if op == 0x6f:
        return "call" if rd == 1 else "jump"
    if op == 0x67:
        if rd == 1:
            return "call"
        return "return" if rd == 0 and rs1 == 1 else "jump"
    if op == 0x63:
        return "branch"
    if op == 0x03:
        return "load"
    if op == 0x23:
        return "store"
    if op == 0x33 and (i >> 25) == 1:
        return "multiply" if ((i >> 12) & 7) < 4 else "divide"
    return "other"


def main():
    path = sys.argv[1]
    a = int(sys.argv[2]) if len(sys.argv) > 2 else 0
    b = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    start, end = (a << 20) | 0x2013, (b << 20) | 0x2013
    counts, on, n = {}, False, 0
    for line in open(path, errors="replace"):
        m = LINE.match(line.strip())
        if not m:
            continue
        i = int(m.group(1), 16)
        if not on:
            on = i == start
            continue
        if i == end:
            break
        c = classify(i)
        counts[c] = counts.get(c, 0) + 1
        n += 1
    order = ["call", "return", "jump", "branch", "load", "store", "multiply", "divide", "other"]
    print(f"instructions in the window: {n:,}")
    for c in order:
        v = counts.get(c, 0)
        print(f"  {c:9s} {v:10,}  {100.0 * v / max(n, 1):5.1f}%")
    j = sum(counts.get(c, 0) for c in ("call", "return", "jump"))
    print(f"  all jumps (calls, returns, other) {j:,}: {3 * j:,} bubbles at 3 each if every one is mispredicted")


if __name__ == "__main__":
    main()
