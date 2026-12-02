#!/usr/bin/env python3
"""saif_to_activity.py — switching activity per clock cycle, from a simulation SAIF, for OpenSTA.

OpenSTA's read_saif keeps activity as toggles per second of the simulation, and annotates a net only
where its driver pin carries the name. Two things go wrong on this design: the simulation clock (10 ns)
is not the clock of every kit (ASAP7 runs near 1 GHz), and ASAP7's flip-flops have only an inverted
output, so the named net is driven by an inverter that read_saif leaves out. This writes one line per net
of the scope instead, "<name> <toggles per cycle> <fraction of time at 1>", with submodule nets named
as the flattened netlist names them (u_dsp.acc[38]); asic/report_ppa.tcl applies them to each net's
driver pin with set_power_activity, the same way for every kit.
Usage: saif_to_activity.py in.saif out.txt [scope path, default tb_isa/dut/u_core] [clock ps, default 10000]
"""
import re, sys

src, dst = sys.argv[1], sys.argv[2]
scope = (sys.argv[3] if len(sys.argv) > 3 else "tb_isa/dut/u_core").split("/")
clk_ps = float(sys.argv[4]) if len(sys.argv) > 4 else 10000.0

tok = re.compile(r"\(|\)|[^\s()]+")
text = open(src).read()
timescale = re.search(r"\(TIMESCALE\s+(\d+)\s*(\w+)\)", text)
unit = {"fs": 1e-3, "ps": 1.0, "ns": 1e3, "us": 1e6}[timescale.group(2)] * float(timescale.group(1))
duration = float(re.search(r"\(DURATION\s+(\d+)\)", text).group(1)) * unit   # in ps
cycles = duration / clk_ps

def unesc(s):
    return re.sub(r"\\(.)", r"\1", s)

path = []            # instance names
stack = []           # what each open parenthesis is
out = []
toks = tok.findall(text)
i = 0
n = len(toks)
while i < n:
    t = toks[i]
    if t == "(":
        head = toks[i + 1]
        if head == "INSTANCE":
            path.append(unesc(toks[i + 2])); stack.append("I"); i += 3; continue
        if head == "NET":
            stack.append("N"); i += 2; continue
        if stack and stack[-1] == "N" and head not in ("T0", "T1", "TX", "TZ", "TB", "TC", "IG"):
            # a net record: (name (T0 a) (T1 b) ... (TC c))
            name = unesc(head); vals = {}
            j = i + 2
            while toks[j] == "(":
                vals[toks[j + 1]] = float(toks[j + 2]); j += 4
            j += 1   # the net's closing parenthesis
            if path[:len(scope)] == scope:
                sub = path[len(scope):]
                full = ".".join(sub + [name]) if sub else name
                tc = vals.get("TC", 0.0); t1 = vals.get("T1", 0.0) * unit
                out.append(f"{full} {tc / cycles:.6g} {t1 / duration:.6g}")
            i = j; continue
        stack.append("O"); i += 2; continue
    if t == ")":
        if stack:
            k = stack.pop()
            if k == "I": path.pop()
        i += 1; continue
    i += 1

with open(dst, "w") as fh:
    fh.write("\n".join(out) + "\n")
print(f"{len(out)} nets, {cycles:.0f} cycles of {clk_ps:.0f} ps")
