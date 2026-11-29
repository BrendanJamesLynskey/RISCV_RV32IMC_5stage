#!/usr/bin/env python3
"""hpm_check.py — the core's hardware counters against cpi_breakdown.py, cycle for cycle.

Usage: hpm_check.py <x.pipe> <x.hpm>

x.hpm is written by the testbench (+hpm=): at every BENCH_MARK retirement, mcycle, minstret and
mhpmcounter3..16 as they stand after that cycle. x.pipe is the same run's pipeline trace. The script
replays the trace through cpi_breakdown.py's tag pipeline and, at each marker, requires
  mcycle == cycles, minstret == retired, mhpmcounter(2+k) == lost cycles of cause k  (k = 1..10),
which is exactly "each counter's total equals the script's attribution". It also checks that the ten
counters sum to cycles - retired. One cycle is outside the trace: the hardware counts the first clock
after reset is released, and the testbench writes its first trace line half a cycle later. That cycle is
an instruction fetch waiting on the I-cache (nothing has retired), so the counters are one cycle and one
I-cache cycle ahead of the script, by the same amount at every marker; the script requires exactly that
constant offset. Exits 1 on any difference.
"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cpi_breakdown as cb

pipe, hpm = sys.argv[1], sys.argv[2]
s = cb.Stream()
with open(pipe) as fh:
    for line in fh:
        if not line.startswith("#"):
            s.feed(line.split())
START_CYCLES = 1     # see the docstring
seen = {}
n = bad = 0
for line in open(hpm):
    f = [int(x) for x in line.split()]
    mark, mcycle, minstret, hw = f[0], f[1], f[2], f[3:]
    occ = seen.get(mark, 0); seen[mark] = occ + 1
    cyc, ret, lost = s.after[mark][occ]
    want = [lost[c] for c in cb.CAUSES]
    cyc += START_CYCLES; want[cb.CAUSES.index('I-cache miss')] += START_CYCLES
    got = hw[:10]
    n += 1
    if (mcycle, minstret) != (cyc, ret) or got != want or sum(got) != cyc - ret:
        bad += 1
        print(f"MISMATCH marker {mark} #{occ}: core cycles {mcycle} instret {minstret} causes {got}; script {cyc} {ret} {want}")
print(f"HPM {'OK' if not bad else 'FAIL'}: {n} marker snapshots, {bad} differ")
sys.exit(1 if bad else 0)
