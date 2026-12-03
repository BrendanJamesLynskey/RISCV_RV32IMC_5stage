#!/usr/bin/env python3
"""CoreMark/MHz from a BRV32P simulation of CoreMark (run_coremark.sh).

Usage: coremark_report.py <console.log> <marks.txt> <stats.txt> --flags "<flags>" --gcc "<gcc --version>"

console.log is the testbench's standard output: CoreMark's own report (through
the +console= sink) and the RESULT line. The run is accepted when:
  - the program ended through tohost with RESULT PASS;
  - CoreMark recognised the seeds (the "2K performance run" or "2K validation
    run" line) and printed no CRC error (list, matrix, state);
  - the only error it counted is the run-time rule ("Must execute for at least
    10 secs"), which a simulation of a few seconds of board time cannot meet.
CoreMark/MHz = iterations x 10^6 / ticks, ticks being mcycle over CoreMark's
timed region (one tick per core clock). The testbench's marker cycles
(BENCH_MARK 0 and 1 around the same region) give a second count, which must
agree with mcycle to within the few instructions between the marker and the
counter read. stats.txt (+stats=) gives the branches and mispredicts in it.
Exits 1 if any check fails.
"""
import argparse
import os
import re
import sys


def cache_kb():
    """The default I- and D-cache sizes in KB, from the RTL's macro defaults (32 bytes per set)."""
    vh = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "rtl", "pkg", "brv32p_cache.vh")
    txt = open(vh).read()
    return [32 * int(re.search(rf"define {c}C_SETS_DEFAULT (\d+)", txt).group(1)) // 1024 for c in "ID"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("console")
    ap.add_argument("marks")
    ap.add_argument("stats")
    ap.add_argument("--flags", required=True)
    ap.add_argument("--gcc", required=True)
    a = ap.parse_args()

    text = open(a.console, errors="replace").read()
    ok = True

    def field(name):
        m = re.search(r"^" + re.escape(name) + r"\s*:\s*(\S+)", text, re.M)
        return m.group(1) if m else None

    res = re.search(r"^RESULT (\S+) (\d+) cycles (\d+) retired", text, re.M)
    if not res or res.group(1) != "PASS":
        print("FAIL: the program did not end with RESULT PASS")
        ok = False
    run = re.search(r"^2K (performance|validation) run parameters for coremark", text, re.M)
    if not run:
        print("FAIL: CoreMark did not recognise the seeds")
        ok = False
    crc_errors = re.findall(r"ERROR! (list|matrix|state) crc.*", text)
    for e in crc_errors:
        print("FAIL: " + e)
        ok = False
    other_errors = [l for l in re.findall(r"^.*ERROR!.*$", text, re.M)
                    if "Must execute for at least 10 secs" not in l and " crc " not in l]
    for e in other_errors:
        print("FAIL: " + e)
        ok = False

    ticks = int(field("Total ticks") or 0)
    iters = int(field("Iterations") or 0)
    marks = {}
    for line in open(a.marks):
        n, c = line.split()
        marks.setdefault(int(n), int(c))
    mark_cycles = marks.get(1, 0) - marks.get(0, 0)
    if not ticks or not iters:
        print("FAIL: no tick or iteration count in the output")
        sys.exit(1)
    if abs(mark_cycles - ticks) > 32:   # the calls into start_time/stop_time
        print(f"FAIL: marker cycles {mark_cycles} and mcycle ticks {ticks} disagree")
        ok = False

    st = {}
    for line in open(a.stats):
        f = line.split()
        if f[0] in ("0", "1"):
            st[int(f[0])] = [int(x) for x in f[1:]]
    d = [y - x for x, y in zip(st[0], st[1])] if 0 in st and 1 in st else None

    cm_mhz = iters * 1e6 / ticks
    print(f"CoreMark {run.group(1) if run else '?'} run: {iters} iterations, {ticks:,} cycles (mcycle), "
          f"{ticks / iters:,.0f} cycles per iteration")
    print(f"  testbench markers: {mark_cycles:,} cycles; program total {int(res.group(2)) if res else 0:,} cycles")
    print(f"  crc: seedcrc {field('seedcrc')} list {field('[0]crclist')} matrix {field('[0]crcmatrix')} "
          f"state {field('[0]crcstate')} final {field('[0]crcfinal')}"
          f"  -> {'validated' if ok else 'NOT validated'} (10 s rule not applicable in simulation)")
    if d:
        cyc, ret, br, mpc, mpj, mpo = d
        print(f"  timed region: {ret:,} instructions, CPI {cyc / ret:.3f}; {br:,} conditional branches, "
              f"{mpc:,} mispredicted ({100.0 * mpc / max(br, 1):.1f}%); {mpj:,} jumps (JAL/JALR) "
              f"redirected in EX; {mpo} other")
    print(f"CoreMark/MHz: {cm_mhz:.3f}  (simulation, cycle-exact RTL; at the 50 MHz board clock: "
          f"{cm_mhz * 50:.1f} iterations/s)")
    print(f"CoreMark/MHz 1.0 : {cm_mhz:.2f} / {a.gcc.split(' (')[0]} {a.gcc.split()[-1]} {a.flags} / "
          f"Stack, on-chip SRAM 1:1 core clock, {cache_kb()[0]} KB 2-way I-cache and {cache_kb()[1]} KB 2-way D-cache 1:1")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
