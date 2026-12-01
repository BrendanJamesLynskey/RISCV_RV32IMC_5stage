#!/usr/bin/env python3
"""check_safety.py — structural checks for REQ-TH-5 and REQ-TH-13 (doc/test_harness.md).

REQ-TH-5  the harness cannot read or write SRAM, ROM, the fuse block, the UART or GPIO registers and cannot change boot_status:
          (a) test_harness.v has no output port other than the allowed ones, boot_status and gpio_out are inputs, and it instantiates
              nothing; (b) in nexys_a7_top.v the only SoC ports the harness drives are the bridge's slot 8 read data, gpio_in, the
              SoC reset, and the CPU's RX (masked); (c) the bridge's slot 8 does not reach any other peripheral's write strobe.
Ownership a shared test (other than the override test) takes every overridable input, so the board's physical inputs cannot change it.
REQ-TH-13 no existing test, program or firmware addresses 0x2000_08xx (so an ISA lockstep run is unchanged by the new slot).
Exit status 0 when every check holds."""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
bad = []

th = open(os.path.join(ROOT, "rtl/board/test_harness.v")).read()
header = th[th.index("module test_harness"):th.index("\n);")]
ports = re.findall(r"^\s*(input|output)\s+wire\s+(?:\[[^\]]*\]\s*)?(\w+)", header, re.M)
outs = {n for d, n in ports if d == "output"}
ins = {n for d, n in ports if d == "input"}
allowed = {"rx_mask", "h_tx", "gpio_in_eff", "remote", "soc_hold", "c_rdata"}
if outs != allowed:
    bad.append(f"test_harness outputs are {sorted(outs)}, allowed {sorted(allowed)}")
for n in ("boot_status", "gpio_out", "perf_cnt"):
    if n not in ins:
        bad.append(f"{n} is not an input of the harness")
body = re.sub(r"//.*", "", th)
if re.search(r"\b(secboot_fuse|axi_sram|gpio|uart|axi_periph_bridge)\s+(#|u_)", body):
    bad.append("test_harness instantiates a peripheral")

top = open(os.path.join(ROOT, "rtl/board/nexys_a7_top.v")).read()
m = re.search(r"test_harness #\(.*?\)\s*u_th \((.*?)\);", top, re.S)
conns = dict(re.findall(r"\.(\w+)\(([^)]*)\)", m.group(1))) if m else {}
if not m:
    bad.append("u_th instance not found in nexys_a7_top.v")
else:
    if conns.get("boot_status") != "boot_status":
        bad.append("boot_status is not wired from the SoC to the harness")
    for p, sig in conns.items():
        if p in outs and not re.fullmatch(r"h_tx|h_rx_mask|gpio_in_w|h_remote|soc_hold|h_rdata", sig.strip()):
            bad.append(f"harness output {p} drives {sig}")

br = open(os.path.join(ROOT, "rtl/bus/axi_periph_bridge.v")).read()
if "if (is_h(war)) h_wr=1;\n      else case(psel(war))" not in br:
    bad.append("bridge: slot 8 write is not exclusive of the other peripherals")

pat = re.compile(r"(0x)?2000_?08[0-9a-fA-F]{2}\b")
hits = []
for sub in ("tests", "firmware", "board/sw", "board/soak", "fpga", "rtos", "tb", "cocotb"):
    for dp, dn, fn in os.walk(os.path.join(ROOT, sub)):
        if "build" in dp.split(os.sep) or "riscv-tests" in dp or os.path.join("tests", "harness") in dp:
            continue
        for f in fn:
            if f.endswith((".c", ".S", ".s", ".h", ".v", ".sv", ".py", ".ld", ".sh", ".hex")) and not f.endswith(".hex"):
                try:
                    for i, l in enumerate(open(os.path.join(dp, f), errors="replace"), 1):
                        if pat.search(l):
                            hits.append(f"{os.path.relpath(os.path.join(dp, f), ROOT)}:{i}")
                except OSError:
                    pass
if hits:
    bad.append("addresses 0x2000_08xx used outside the harness' own files: " + ", ".join(hits[:6]))

# REQ-TH-16: every "# target-specific: <aspect>" marker in the shared tests names a row of the permitted-differences table
doc = open(os.path.join(ROOT, "doc/test_harness.md")).read()
for sub in ("tests/harness/test_shared.py", "board/harness/harness.py"):
    for i, l in enumerate(open(os.path.join(ROOT, sub)), 1):
        m = re.search(r"# target-specific: (.+?)\s*$", l)
        if m and f"| {m.group(1)} " not in doc:
            bad.append(f"{sub}:{i}: target-specific code without a row '{m.group(1)}' in the permitted-differences table")

# ownership rule (doc/test_harness.md, permitted differences, "Physical inputs"): the physical inputs are arbitrary on the board, so a shared
# test that needs inputs takes all of them: outside test_override every stimulus goes through Harness.set_all or a hex word (a full mask)
ts = open(os.path.join(ROOT, "tests/harness/test_shared.py")).read()
rest = re.sub(r"def test_override\(.*?\n(?=def )", "", ts, flags=re.S)
for call in re.findall(r"\.(set_from_text|set_switches|press)\(", rest):
    bad.append(f"test_shared.py: {call}() outside test_override sets a partial mask; use set_all (every switch and button)")
if "h.set_all(" not in rest:
    bad.append("test_shared.py: the stft test does not take every input (set_all)")
for sw in re.findall(r'"--switches",\s*"([^"]*)"', ts):
    if not re.fullmatch(r"0x[0-9a-fA-F]+", sw):
        bad.append(f"test_shared.py: soak --switches {sw!r} is a partial mask; pass a hex word (all of SW0..SW14 and the buttons)")

for b in bad:
    print("FAIL", b)
print("check_safety:", "FAIL" if bad else "PASS (REQ-TH-5 structure, REQ-TH-13 no existing user of 0x2000_08xx, REQ-TH-16 every target-specific marker has a row, shared tests take every input)")
sys.exit(1 if bad else 0)
