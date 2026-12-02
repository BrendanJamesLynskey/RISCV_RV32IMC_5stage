#!/usr/bin/env python3
"""A trace-driven timing model of BRV32P, with an optional F pipeline.

Usage: dspcmp_model.py <spike commit log> <objdump -d -M no-aliases,numeric> [L ...]

Prints, for each BENCH_MARK pair (m, m+1), the instructions between them, the
instruction mix by class, and the cycles the model predicts for FP latency L
(default 3). Used by dspcmp_report.py, which checks the model against the
RTL's measured cycles on every window that uses neither Xbrvdsp nor FP, and
then applies it to the F build: that is the estimate, not a measurement.

The model: one instruction issues per cycle, in order, in program order from
Spike's commit log (so the path is exact). An instruction waits until its
source registers are ready. Costs taken from the RTL and its documents
(doc/cpi_breakdown.md, measured by tests/bench/cpi_micro.S):

  load, multiply result   ready 2 cycles after issue: 1 bubble to a dependent
                          instruction (load-use, mul-use: measured 1 each)
  branch                  the core's predictor, modelled exactly as
                          rtl/core/branch_predictor.v's default: 256 two-bit
                          counters by pc[8:1] (reset 01), a 64-entry tagged
                          BTB by pc[6:1]; predicted taken only on a BTB hit
                          with the counter's MSB set; a mispredict costs 3
                          bubbles (measured)
  JAL, JALR               3 bubbles every time: they never train the
                          predictor (doc/cpi_breakdown.md)
  straddle                1 bubble when a redirect lands on a 32-bit
                          instruction at 2 mod 4
  store                   a one-entry write buffer (rtl/cache/dcache.v): a
                          store waits while the previous one is still draining,
                          W cycles (WBUF, fitted: dspcmp_report.py prints the
                          fit)
  caches                  2 KB, two-way, 16-byte lines, LRU, for instructions
                          and data (rtl/cache/icache.v, dcache.v; write-allocate);
                          a miss costs the mean penalty measured in
                          doc/cache_sweeps.md: 14 cycles (I), 13 (D)
  not modelled            the divider (no window divides; the model stops if
                          one does), misses queueing behind each other

The F pipeline assumed (a small in-order FPU beside EX, as in 32-bit cores with
F; an assumption, not a design in this repository):

  fadd, fsub, fmul, fmadd, fmsub, fnmadd, fnmsub   pipelined, latency L, one per cycle
  fdiv, fsqrt                                      iterative: 16 cycles, blocking
  compares, min/max, sign injection, moves,
  conversions, classify                            latency 2
  flw                                              as lw (latency 2); fsw as sw
"""
import re
import sys
from collections import Counter

WBUF = 4            # write-buffer drain, cycles (fitted by dspcmp_report.py: 4)
MISPREDICT = 3
JUMP = 3
FDIV = 16
I_MISS, D_MISS = 14, 13


class Cache:
    """2 KB, 2 ways, 16-byte lines, LRU: True on a hit."""
    def __init__(self):
        self.sets = [[None, None] for _ in range(64)]

    def access(self, addr):
        line = addr >> 4
        s = self.sets[line & 63]
        if s[0] == line:
            return True
        if s[1] == line:
            s[0], s[1] = s[1], s[0]
            return True
        s[1] = s[0]
        s[0] = line
        return False

LOADS = {"lb", "lh", "lw", "lbu", "lhu", "flw", "c.lw", "c.lwsp", "c.flw", "c.flwsp"}
STORES = {"sb", "sh", "sw", "fsw", "c.sw", "c.swsp", "c.fsw", "c.fswsp"}
BRANCHES = {"beq", "bne", "blt", "bge", "bltu", "bgeu", "c.beqz", "c.bnez"}
JUMPS = {"jal", "jalr", "c.j", "c.jal", "c.jr", "c.jalr"}
MULS = {"mul", "mulh", "mulhsu", "mulhu"}
DIVS = {"div", "divu", "rem", "remu"}
FMA = {"fadd.s", "fsub.s", "fmul.s", "fmadd.s", "fmsub.s", "fnmadd.s", "fnmsub.s"}
FDIVS = {"fdiv.s", "fsqrt.s"}
C_RMW = {"c.add", "c.sub", "c.and", "c.or", "c.xor", "c.addi", "c.slli", "c.srli", "c.srai", "c.andi",
         "c.addi16sp"}
REG = re.compile(r"^[xf]\d+$")


def klass(m):
    if m in FMA:
        return "fp-arith"
    if m in FDIVS:
        return "fp-div"
    if m in ("flw", "c.flw", "c.flwsp"):
        return "fp-load"
    if m in ("fsw", "c.fsw", "c.fswsp"):
        return "fp-store"
    if m.startswith("f") and not m.startswith("fence"):
        return "fp-other"
    if m in LOADS:
        return "load"
    if m in STORES:
        return "store"
    if m in BRANCHES:
        return "branch"
    if m in JUMPS:
        return "jump"
    if m in MULS:
        return "mul"
    if m in DIVS:
        return "div"
    if m.startswith(".insn") or m.startswith("0x") or m == "custom":
        return "xbrvdsp"
    return "alu"


def parse_dis(path):
    """pc -> (mnemonic, size, dest, sources)"""
    out = {}
    line_re = re.compile(r"^\s*([0-9a-f]+):\s+([0-9a-f]+)\s+(\S+)\s*(.*)$")
    for line in open(path):
        m = line_re.match(line)
        if not m:
            continue
        pc, enc, mn, ops = int(m.group(1), 16), m.group(2), m.group(3), m.group(4)
        ops = ops.split("#")[0].split("<")[0]
        toks = [t for t in re.split(r"[,\s()]+", ops) if t]
        regs = [t for t in toks if REG.match(t)]
        size = len(enc) // 2
        dst, srcs = None, regs
        if mn in STORES or mn in BRANCHES or mn in ("c.j", "c.jr") or mn.startswith("fence") or mn.startswith("ecall"):
            dst = None
        elif mn in ("c.jal",):
            dst, srcs = "x1", []
        elif mn == "c.jalr":
            dst = "x1"
        elif mn in C_RMW:
            dst = regs[0] if regs else None
        elif regs and toks and REG.match(toks[0]):
            dst, srcs = regs[0], regs[1:]
        if dst == "x0":
            dst = None
        srcs = [r for r in srcs if r != "x0"]
        out[pc] = (mn, size, dst, srcs)
    return out


def commits(path):
    pc_re = re.compile(r"^core\s+\d+: \d+ 0x([0-9a-f]+) \((0x[0-9a-f]+)\)")
    mem_re = re.compile(r" mem 0x([0-9a-f]+)")
    for line in open(path):
        m = pc_re.match(line)
        if m:
            a = mem_re.search(line)
            yield int(m.group(1), 16), int(m.group(2), 16), int(a.group(1), 16) if a else None


def marker(raw):
    if raw & 0xFFFFF == 0x02013 and (raw >> 15) & 0x1F == 0:
        return raw >> 20
    return None


def run(log, dis, lats=(3,), wbuf=WBUF):
    """{marker m: {"instrs", "mix", "cycles": {L: c}}} for every pair (m, m+1), m even."""
    prog = parse_dis(dis)
    trace = list(commits(log))
    res = {}
    for L in lats:
        lat = {"load": 2, "fp-load": 2, "mul": 2, "fp-arith": L, "fp-other": 2}
        ready = {}
        bht, btb = [1] * 256, {}
        icache, dcache = Cache(), Cache()
        t, wfree, pending, open_at, mix = 0, 0, 0, {}, {}
        for i, (pc, raw, addr) in enumerate(trace):
            mn, size, dst, srcs = prog.get(pc, ("?", 4 if raw & 3 == 3 else 2, None, []))
            k = klass(mn)
            if not icache.access(pc):
                pending += I_MISS
            if size == 4 and (pc & 15) == 14 and not icache.access(pc + 2):
                pending += I_MISS
            t = max([t + 1 + pending] + [ready.get(r, 0) for r in srcs])
            pending = 0
            if addr is not None and addr < 0x80010000 and not dcache.access(addr):
                t += D_MISS
            if k == "div":
                raise SystemExit(f"dspcmp_model.py: a divide at {pc:#x}; the model has no divider")
            if k == "fp-div":
                pending = FDIV - 1
            if k in ("store", "fp-store"):
                start = max(t + 1, wfree)            # MEM is the cycle after issue
                t += start - (t + 1)
                wfree = start + wbuf
            if dst:
                ready[dst] = t + lat.get(k, 1)
            nxt = trace[i + 1][0] if i + 1 < len(trace) else pc + size
            taken = nxt != pc + size
            redirect = False
            if k == "branch":
                idx, bi, tag = (pc >> 1) & 255, (pc >> 1) & 63, pc >> 7
                pred = btb.get(bi) == tag and bht[idx] >= 2
                if pred != taken:
                    pending += MISPREDICT
                    redirect = True
                bht[idx] = min(3, bht[idx] + 1) if taken else max(0, bht[idx] - 1)
                if taken:
                    btb[bi] = tag
                redirect = redirect or taken
            elif k == "jump":
                pending += JUMP
                redirect = True
            if redirect and nxt % 4 == 2:
                nraw = trace[i + 1][1] if i + 1 < len(trace) else 0
                if nraw & 3 == 3:
                    pending += 1
            n = marker(raw)
            if n is not None:
                if n % 2 == 0:
                    open_at[n] = (t, i)
                    mix[n] = Counter()
                elif n - 1 in open_at:
                    t0, i0 = open_at.pop(n - 1)
                    r = res.setdefault(n - 1, {"instrs": i - i0, "mix": dict(mix.pop(n - 1)), "cycles": {}})
                    r["cycles"][L] = t - t0
            for m in mix:
                mix[m][k] += 1
    return res


if __name__ == "__main__":
    lats = tuple(int(v) for v in sys.argv[3:]) or (3,)
    for m, r in sorted(run(sys.argv[1], sys.argv[2], lats).items()):
        print(m, r["instrs"], r["cycles"], r["mix"])
