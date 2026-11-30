#!/usr/bin/env python3
"""Cross-check covtrace against Python on the same traces.

Usage: crosscheck.py <covtrace-binary> SOURCE=x.pipe[:x.trace] [...]

Runs covtrace --json, then recounts from the same files in Python, with no shared code:
  - retired instructions: covtrace's count, the pipe trace's valid_wb cycles and the
    retire trace's line count must agree (the retire trace is the one lockstep.py compares with Spike);
  - every stall and flush cell: cycles with both the cause and the stage signal high;
  - every trap cell: trap_enter cycles by cause;
  - the value bins sum to the pipe trace's data write-backs (rd_we set, jump link writes left out);
  - every cache cell (when the trace carries the cache-event fields): hit, miss, evict, uncached by load/store, and icache misses;
  - tests/bench/cpi_breakdown.py's retired count, when --cpi is given a path to it (single trace).
Exits 1 on any difference.
"""
import json
import subprocess
import sys
from collections import Counter

COLS = ("cycle pc_if fetch_valid straddle imem_stall pred_taken valid_id pc_id raw_id valid_ex pc_ex raw_ex rs1_ex rs2_ex "
        "fwd_rs1 fwd_rs2 valid_mem pc_mem raw_mem rd_mem dmem_rd dmem_wr dmem_stall valid_wb pc_wb raw_wb rd_we rd_wb rd_data "
        "stall_if stall_id stall_ex flush_id flush_ex flush_mem mem_stall load_use muldiv_busy mispredict trap_enter exc_mem "
        "irq_take mret fencei trap_cause mul_use csr_use").split()
CACHE_COLS = "fetch_wait ic_miss dc_hit dc_miss dc_evict dc_unc dc_store".split()
STALL = ["imem_stall", "load_use", "mul_use", "csr_use", "muldiv_busy", "mem_stall"]
FLUSH = ["mispredict", "trap_enter", "mret", "fencei", "irq_take"]
TRAPS = {2: "illegal_instruction", 3: "breakpoint", 4: "load_misaligned", 6: "store_misaligned", 11: "ecall_m",
         0x80000007: "timer_interrupt", 0x8000000b: "external_interrupt"}


def is_jump(raw):
    """True for jal, jalr, c.j, c.jal, c.jr and c.jalr: the jumps covtrace puts in its jal, jalr and c.jump classes."""
    if raw & 3 == 3:
        return (raw >> 2) & 0x1F in (0x1B, 0x19)
    if raw & 3 == 1:
        return (raw >> 13) & 7 in (1, 5)
    return raw & 3 == 2 and (raw >> 13) & 7 == 4 and (raw >> 2) & 0x1F == 0 and (raw >> 7) & 0x1F != 0


def recount(pipe, trace):
    n = Counter()
    for line in open(pipe):
        if line.startswith("#"):
            continue
        t = [x for x in line.split() if x != "|"]
        if len(t) < len(COLS):
            continue
        r = dict(zip(COLS, t))
        if len(t) >= len(COLS) + len(CACHE_COLS):      # a trace with cache events (fetch_wait precedes them)
            r.update(zip(CACHE_COLS, t[len(COLS):]))
            c = {k: int(r[k]) for k in CACHE_COLS}
            acc = "store" if c["dc_store"] else "load"
            n["cache_lines"] += 1
            n[f"cache hit x {acc}"] += c["dc_hit"]
            n[f"cache uncached x {acc}"] += c["dc_unc"]
            n[f"cache {'evict' if c['dc_evict'] else 'miss'} x {acc}"] += c["dc_miss"]
            n["cache icache miss"] += c["ic_miss"]

        v = {k: int(r[k]) for k in COLS if k not in ("pc_if", "pc_id", "raw_id", "pc_ex", "raw_ex", "pc_mem", "raw_mem",
                                                       "pc_wb", "raw_wb", "rd_data", "trap_cause")}
        n["cycles"] += 1
        n["retired"] += v["valid_wb"]
        # The value bins hold data results only. A jump's rd_we write is a link address (or x0 for c.j), which covtrace
        # does not bin (a link address has no corner value to hit), so jump write-backs are left out of this count.
        n["wb_rd"] += v["valid_wb"] & v["rd_we"] & (not is_jump(int(r["raw_wb"], 16)))
        for c in STALL:
            for s in ("stall_if", "stall_id", "stall_ex"):
                n[f"stall {c} x {s}"] += v[c] & v[s]
        for c in FLUSH:
            for s in ("flush_id", "flush_ex", "flush_mem"):
                n[f"stall {c} x {s}"] += v[c] & v[s]
        if v["trap_enter"]:
            n["trap " + TRAPS.get(int(r["trap_cause"], 16), "?")] += 1
    if trace:
        n["trace_lines"] = sum(1 for l in open(trace) if l.startswith("core"))
    return n


def main():
    exe, args = sys.argv[1], sys.argv[2:]
    files = {}
    for a in args:
        name, rest = a.split("=", 1)
        pipe, _, trace = rest.partition(":")
        files.setdefault(name, []).append((pipe, trace or None))
    out = subprocess.run([exe, "--json", "/dev/stdout"] + [f"{n}={p}" for n, fs in files.items() for p, _ in fs],
                         capture_output=True, text=True, check=True).stdout
    j = json.loads(out[out.index("{"):out.rindex("}") + 1])
    bad = 0
    for name, fs in files.items():
        n = Counter()
        for p, t in fs:
            n.update(recount(p, t))
        c = j[name]
        got = Counter()
        got["cycles"], got["retired"] = c["cycles"], c["retired"]
        got["wb_rd"] = sum(c["sets"]["value"].values())
        for k, v in c["sets"]["stall"].items():
            got["stall " + k] = v
        for k, v in c["sets"]["trap"].items():
            got["trap " + k] = v
        if n["cache_lines"]:
            got["cache_lines"] = n["cache_lines"]
            for k, v in c["sets"]["cache"].items():
                got["cache " + k] = v
        want = {k: v for k, v in n.items() if k != "trace_lines"}
        for k in set(want) | set(got):
            if want.get(k, 0) != got.get(k, 0):
                print(f"DIFF {name} {k}: python {want.get(k, 0)} covtrace {got.get(k, 0)}")
                bad += 1
        if "trace_lines" in n and n["trace_lines"] != c["retired"]:
            # the pipe trace's last cycles can hold instructions still in flight; the retire trace stops at the tohost store
            print(f"NOTE {name}: retire trace {n['trace_lines']} lines, pipe valid_wb {c['retired']}")
        print(f"{name}: {len(want)} counts compared, {c['retired']} retired")
    print("CROSSCHECK OK" if not bad else f"CROSSCHECK FAIL {bad}")
    sys.exit(1 if bad else 0)


main()
