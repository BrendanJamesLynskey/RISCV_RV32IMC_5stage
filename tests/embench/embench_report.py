#!/usr/bin/env python3
"""Per-benchmark table and scores for Embench IoT 1.0 on BRV32P (run_embench.sh).

Usage: embench_report.py <build dir> <embench baseline-data dir>

Reads, from the build directory: speed/runs/<bench>.log (the testbench output:
"mcycle <start> <stop>", "marks <cycles>", RESULT), speed/runs/<bench>.stats
(+stats=: retired instructions, branches and mispredicts at each marker),
speed_end.txt (where each program's data ends), the ELF files of the size build,
and cpi/<bench>.cpi if the CPI step ran. Computes the scores the way Embench's
pylib/embench_core.py does (geometric mean; geometric SD exp(sqrt(mean of
ln(r/gm)^2)); range gm*gsd - gm/gsd) so the result can be checked against the
lines Embench's own benchmark_speed.py and benchmark_size.py printed
(speed.txt, size.txt), and prints a Markdown table.

Speed: time = mcycle difference / 1000 ms (the benchmarks are built for
CPU_MHZ = 1, so this is the time at 1 MHz); ratio = reference time / time, the
reference being Embench's Cortex-M4 data. The geometric mean is the speed per
MHz; times the board's 50 MHz it is the speed at that clock.
Size: the .text sections of the -Os build with dummy libraries, divided by the
reference sizes; smaller is better.
"""
import json
import math
import os
import re
import subprocess
import sys


def gstats(vals):
    n = len(vals)
    gm = math.exp(sum(math.log(v) for v in vals) / n)
    gsd = math.exp(math.sqrt(sum(math.log(v / gm) ** 2 for v in vals) / n))
    return gm, gsd, gm * gsd - gm / gsd


def text_size(elf):
    out = subprocess.run(["riscv64-unknown-elf-size", "-A", elf], capture_output=True, text=True).stdout
    return sum(int(f[1]) for f in (l.split() for l in out.splitlines()) if len(f) >= 3 and f[0].startswith(".text"))


def main():
    bd, base = sys.argv[1], sys.argv[2]
    ref_speed = json.load(open(os.path.join(base, "speed.json")))
    ref_size = {k: v["text"] for k, v in json.load(open(os.path.join(base, "size.json"))).items()}
    ends = {}
    if os.path.exists(os.path.join(bd, "speed_end.txt")):
        for line in open(os.path.join(bd, "speed_end.txt")):
            b, e = line.split()
            ends[b] = int(e)

    rows, speed_r, size_r, missing = [], [], [], []
    for b in sorted(ref_speed):
        row = {"b": b}
        log = os.path.join(bd, "speed", "runs", b + ".log")
        if os.path.exists(log):
            t = open(log, errors="replace").read()
            m = re.search(r"^mcycle (\d+) (\d+)", t, re.M)
            k = re.search(r"^marks (\d+)", t, re.M)
            ok = bool(re.search(r"^RESULT PASS", t, re.M)) and m and k
            if ok:
                cyc = int(m.group(2)) - int(m.group(1))
                row.update(cyc=cyc, marks=int(k.group(1)), ms=cyc / 1000.0)
                row["rel"] = ref_speed[b] / row["ms"]
                speed_r.append(row["rel"])
            else:
                row["fail"] = True
        else:
            missing.append(b)
        st = os.path.join(bd, "speed", "runs", b + ".stats")
        if os.path.exists(st):
            s = {}
            for line in open(st):
                f = line.split()
                if f[0] in ("0", "1"):
                    s.setdefault(int(f[0]), [int(x) for x in f[1:]])
            if 0 in s and 1 in s:
                d = [y - x for x, y in zip(s[0], s[1])]
                row.update(ins=d[1], br=d[2], mpc=d[3], mpj=d[4])
        cpi = os.path.join(bd, "cpi", b + ".cpi")
        if os.path.exists(cpi):
            row["cpi_md"] = open(cpi).read()
        elf = os.path.join(bd, "size", "src", b, b)
        if os.path.exists(elf):
            row["text"] = text_size(elf)
            row["srel"] = row["text"] / ref_size[b]
            size_r.append(row["srel"])
        if b in ends:
            row["end"] = ends[b]
        rows.append(row)

    print("| Benchmark | Cycles (timed, warm) | Time at 1 MHz (ms) | Reference (ms) | Speed ratio | Instructions | CPI "
          "| Mispredicted branches | JAL/JALR | .text -Os (B) | Size ratio | Fits 32 KB |")
    print("|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|")
    for r in rows:
        if "cyc" in r:
            sp = f"{r['cyc']:,} | {r['ms']:,.1f} | {ref_speed[r['b']]:,} | {r['rel']:.2f}"
        else:
            sp = "failed | - | {:,} | -".format(ref_speed[r["b"]]) if r.get("fail") else f"not run | - | {ref_speed[r['b']]:,} | -"
        ins = f"{r['ins']:,} | {r['cyc'] / r['ins']:.3f} | {r['mpc']:,} of {r['br']:,} | {r['mpj']:,}" \
            if "ins" in r and "cyc" in r else "- | - | - | -"
        sz = f"{r['text']:,} | {r['srel']:.2f}" if "text" in r else "- | -"
        fit = ("yes" if r["end"] + 8192 <= 32768 else f"no ({r['end'] / 1024:.1f} KB + stack)") if "end" in r else "-"
        print(f"| {r['b']} | {sp} | {ins} | {sz} | {fit} |")
    print()
    if speed_r:
        gm, gsd, rng = gstats(speed_r)
        print(f"Speed (per MHz, {len(speed_r)} benchmarks): geometric mean {gm:.3f}, geometric SD {gsd:.3f}, "
              f"range {rng:.3f} (one GSD: {gm / gsd:.3f} to {gm * gsd:.3f}); at the 50 MHz board clock {50 * gm:.1f}")
    if size_r:
        gm, gsd, rng = gstats(size_r)
        print(f"Size ({len(size_r)} benchmarks): geometric mean {gm:.3f}, geometric SD {gsd:.3f}, range {rng:.3f}")
    if missing:
        print("Not run: " + ", ".join(missing))
    for name in ("speed.txt", "size.txt"):
        p = os.path.join(bd, name)
        if os.path.exists(p):
            print(f"\nEmbench's own {name.split('.')[0]} output:\n")
            print("```\n" + open(p).read().rstrip() + "\n```")


if __name__ == "__main__":
    main()
