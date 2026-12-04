#!/usr/bin/env python3
"""Write the figures of the Verification Plan (BRV32P-VP) as SVG, Python stdlib only.

  python3 doc/formal/fig/make_vp_figs.py

vp_layers.svg    the verification layers, their reference, where they run and their result
vp_lockstep.svg  the Spike lockstep flow (ISA, directed and random programs)
vp_uvm.svg       the UVM 1.2 environment around the SoC (xsim)
vp_coverage.svg  covtrace functional coverage per bin set and source
vp_bugs.svg      bugs found and fixed, by the method that found them

Every number is copied from the repository document named in the figure's own source note.
"""
import os
from html import escape

HERE = os.path.dirname(os.path.abspath(__file__))
INK, MUT, LINE, BG2 = "#141414", "#55554f", "#9a9a94", "#f3f3f0"
BLUE, GREEN, VERM, ORANGE, SKY, PINK = "#0072B2", "#009E73", "#D55E00", "#E69F00", "#56B4E9", "#CC79A7"
FONT = "Arial, Helvetica, sans-serif"


class Svg:
    def __init__(self, w, h):
        self.w, self.h, self.items = w, h, []

    def rect(self, x, y, w, h, fill="white", stroke=INK, sw=1.2, rx=4, dash=None):
        d = f' stroke-dasharray="{dash}"' if dash else ""
        self.items.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" '
                          f'stroke="{stroke}" stroke-width="{sw}"{d}/>')

    def text(self, x, y, s, size=12, anchor="start", weight="normal", fill=INK, italic=False):
        st = ' font-style="italic"' if italic else ""
        self.items.append(f'<text x="{x}" y="{y}" font-size="{size}" text-anchor="{anchor}" '
                          f'font-weight="{weight}" fill="{fill}"{st}>{escape(s)}</text>')

    def lines(self, x, y, rows, size=12, anchor="start", weight="normal", fill=INK, gap=None):
        gap = gap or size * 1.25
        for i, r in enumerate(rows):
            self.text(x, y + i * gap, r, size, anchor, weight if i == 0 else "normal", fill)

    def arrow(self, x1, y1, x2, y2, col=INK, sw=1.4, label=None, lx=None, ly=None):
        self.items.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{col}" stroke-width="{sw}" '
                          f'marker-end="url(#ah)"/>')
        if label:
            self.text(lx if lx is not None else (x1 + x2) / 2, ly if ly is not None else (y1 + y2) / 2 - 4,
                      label, 11, "middle", fill=MUT)

    def poly(self, pts, col=INK, sw=1.4, dash=None):
        p = " ".join(f"{x},{y}" for x, y in pts)
        d = f' stroke-dasharray="{dash}"' if dash else ""
        self.items.append(f'<polyline points="{p}" fill="none" stroke="{col}" stroke-width="{sw}"{d} '
                          'marker-end="url(#ah)"/>')

    def save(self, name):
        head = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.w} {self.h}" width="{self.w}" '
                f'height="{self.h}" font-family="{FONT}">\n'
                '<defs><marker id="ah" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" '
                f'orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{INK}"/></marker></defs>\n'
                f'<rect x="0" y="0" width="{self.w}" height="{self.h}" fill="white"/>\n')
        with open(os.path.join(HERE, name), "w", encoding="utf-8") as f:
            f.write(head + "\n".join(self.items) + "\n</svg>\n")
        print("wrote", name)


# Figures are 760 units wide and print at about 170 mm (643 CSS px), so 14.5 units is about 9.2 pt:
# no text is smaller than F. Titles and sources are in the document's captions.
F, FB = 14.5, 15.5
GAP = 20

# ---------------------------------------------------------------- 1. layers
WHERE = {"push": ("CI, every push", BLUE), "rtl": ("CI on RTL change, nightly", SKY),
         "night": ("nightly", GREEN), "local": ("local, Vivado xsim", ORANGE),
         "board": ("FPGA board", VERM), "sec": ("CI cycles, local TVLA", PINK)}


def layers():
    rows = [
        ("Spike lockstep: ISA, directed tests", "Spike, every retired instruction", "base", "push",
         "147 of 147 tests"),
        ("riscv-formal on the retire stream", "the ISA, as formal properties", "V1", "rtl",
         "76 of 76 checks, depth 12-28"),
        ("SVA proofs: fabric, D-cache, fuses, Zkr", "hand-written properties", "V1", "rtl",
         "fabric unbounded; cache depth 11"),
        ("Directed tests, seeded RTL faults", "self-checks and Spike", "base", "push",
         "each extension's mutants caught"),
        ("Random programs, covtrace coverage", "Spike, every retired instruction", "V2", "push",
         "40 of 40 seeds; bin sets >= 80%"),
        ("Unit benches, pyuvm D-cache env", "Python models from the spec", "V3", "rtl",
         "36 of 36 tests; 287 of 287 bins"),
        ("Mutation check of the benches", "the benches themselves", "V3", "night",
         "125 of 129 killed; 4 equivalent"),
        ("UVM 1.2 environment, whole SoC", "Spike and interrupt rules", "V4", "local",
         "56 of 56 runs; 1,164 interrupts"),
        ("Board soak on the Nexys A7", "Spike signature per program", "board", "board",
         "431,759 programs; 0 core faults"),
        ("Side channel: cycles and TVLA", "zero spread; abs(t) < 4.5", "SEC", "sec",
         "0-cycle spread; TVLA simulated"),
    ]
    W, top, rh = 760, 6, 52
    s = Svg(W, top + rh * len(rows) + 62)
    for i, (name, ref, stage, where, res) in enumerate(rows):
        y = top + i * rh
        lab, col = WHERE[where]
        s.rect(6, y, W - 12, rh - 5, fill=BG2 if i % 2 == 0 else "white", stroke=LINE, sw=0.8, rx=3)
        s.rect(6, y, 10, rh - 5, fill=col, stroke=col, sw=0, rx=2)
        s.text(26, y + 20, name, FB, weight="bold")
        s.text(26, y + 39, ref, F, fill=MUT)
        s.text(W - 14, y + 20, f"{stage} | {lab}", F, "end")
        s.text(W - 14, y + 39, res, F, "end", "bold")
    y = top + rh * len(rows) + 6
    for j, k in enumerate(("push", "rtl", "night", "local", "board", "sec")):
        lab, c = WHERE[k]
        lx, ly = 6 + (j % 3) * 250, y + (j // 3) * 26
        s.rect(lx, ly, 15, 15, fill=c, stroke=c, sw=0, rx=2)
        s.text(lx + 22, ly + 13, lab, F)
    s.save("vp_layers.svg")


# ---------------------------------------------------------------- 2. lockstep
def lockstep():
    W, H = 760, 430
    s = Svg(W, H)
    # column 1: programs and ELF
    s.rect(6, 6, 232, 148, fill=BG2)
    s.lines(16, 28, ["Programs", "riscv-tests rv32ui/um/uc/ua", "  plain and with C", "tests/directed/*.S",
                     "gen_random.py <seed>", "ML-KEM-512 whole runs"], F, weight="bold", gap=GAP + 2)
    s.rect(6, 186, 232, 52)
    s.lines(122, 207, ["gcc and link.ld:", "one ELF"], F, "middle", gap=GAP)
    s.arrow(122, 154, 122, 186)
    # column 2: the two simulators
    s.rect(274, 6, 236, 100, stroke=BLUE, sw=2)
    s.lines(284, 28, ["BRV32P RTL in Icarus", "tests/isa/tb_isa.v", "+trace= retire trace", "+pipe= pipeline trace"],
            F, weight="bold", gap=GAP + 2)
    s.rect(274, 162, 236, 100, stroke=GREEN, sw=2)
    s.lines(284, 184, ["Spike (riscv-isa-sim)", "--priv=m --log-commits", "revision fb225a5 in CI",
                       "independent of the RTL"], F, weight="bold", gap=GAP + 2)
    s.poly([(238, 212), (250, 212), (250, 56), (274, 56)])
    s.arrow(250, 212, 274, 212)
    # column 3: compare and verdict
    s.rect(546, 54, 208, 124, fill=BG2, sw=2)
    s.lines(556, 76, ["lockstep.py", "per retirement:", "pc, encoding,", "register write,", "store"], F,
            weight="bold", gap=GAP + 2)
    s.poly([(510, 56), (528, 56), (528, 100), (546, 100)])
    s.poly([(510, 212), (528, 212), (528, 140), (546, 140)])
    s.rect(546, 210, 208, 52, stroke=VERM, sw=1.8)
    s.lines(556, 231, ["first mismatch fails", "the test, with context"], F, gap=GAP)
    s.arrow(650, 178, 650, 210)
    # bottom row: pipe consumers
    s.rect(274, 300, 236, 52, stroke=SKY, sw=2)
    s.lines(284, 321, ["pipeview.py: rebuilt", "pipeline = stage regs"], F, gap=GAP)
    s.rect(546, 300, 208, 52, stroke=SKY, sw=2)
    s.lines(556, 321, ["covtrace: 6 bin sets,", "empty cells listed"], F, gap=GAP)
    s.poly([(274, 84), (264, 84), (264, 326), (274, 326)], col=BLUE, sw=1.6, dash="5,3")
    s.arrow(510, 326, 546, 326)
    s.lines(6, 276, ["Not compared: load", "addresses, CSR writes,", "counter values.", "Self-checking only:",
                     "timer_irq, dsp_irq,", "periph_uncached."], F, fill=MUT, gap=GAP)
    s.save("vp_lockstep.svg")


# ---------------------------------------------------------------- 3. UVM
def uvm():
    W, H = 760, 540
    s = Svg(W, H)
    # env
    s.rect(6, 6, 414, H - 12, sw=1.6)
    s.text(22, 28, "brv32p_test > brv32p_env", FB, weight="bold")
    ag = [("rvfi_agent (passive)", "rvfi_monitor: one item", "per retired instruction", BLUE),
          ("prog_agent", "loads a V2 program (--irq)", "and its interrupt context", PINK),
          ("mem_agent", "wait-state profile of the", "AXI memory, varied in a run", ORANGE),
          ("irq_agent", "pulses gpio_in[0] at random;", "notes each interrupt taken", VERM)]
    for i, (n, a, b, c) in enumerate(ag):
        y = 42 + i * 70
        s.rect(22, y, 244, 62, stroke=c, sw=2)
        s.text(32, y + 19, n, FB, weight="bold")
        s.text(32, y + 38, a, F)
        s.text(32, y + 56, b, F)
    s.rect(280, 322, 130, 70, stroke=GREEN, sw=1.4, dash="5,3")
    s.lines(290, 343, ["Spike commit", "log, same ELF,", "read offline"], F, weight="bold", gap=GAP)
    s.rect(22, 410, 186, 112, fill=BG2, stroke=GREEN, sw=2)
    s.lines(32, 431, ["scoreboard", "every insn vs Spike;", "entry, mepc, mcause,", "mret, nothing lost"],
            F, weight="bold", gap=GAP + 2)
    s.rect(220, 410, 190, 112, fill=BG2, stroke=SKY, sw=2)
    s.lines(230, 431, ["brv32p_cov", "class x hazard", "cause x instruction", "wait profile"],
            F, weight="bold", gap=GAP + 2)
    s.poly([(22, 73), (13, 73), (13, 466), (22, 466)])
    s.poly([(345, 392), (345, 400), (115, 400), (115, 410)])
    s.arrow(208, 466, 220, 466)
    # DUT
    s.rect(440, 6, 314, 350, fill=BG2, sw=1.6)
    s.text(450, 28, "tb_uvm_top", FB, weight="bold")
    s.rect(450, 40, 294, 268, stroke=BLUE, sw=2)
    s.rect(460, 50, 136, 50, stroke=LINE)
    s.lines(468, 70, ["RVFI port", "(formal build)"], F, weight="bold", gap=GAP - 2)
    s.rect(460, 186, 136, 52, stroke=ORANGE, sw=1.6)
    s.lines(468, 207, ["SRAM model", "random waits"], F, weight="bold", gap=GAP - 2)
    s.lines(608, 70, ["brv32p_soc", "board RTL:", "core, caches,", "AXI fabric,", "GPIO, UART,", "timer"], F,
            weight="bold", gap=GAP + 2)
    s.lines(450, 328, ["rvfi_if, irq_if, mem_if in config_db"], F, fill=MUT)
    s.arrow(460, 73, 266, 73)
    s.arrow(266, 143, 450, 143)
    s.arrow(266, 213, 460, 213)
    s.arrow(266, 283, 450, 283)
    s.text(358, 137, "program", F, "middle", fill=MUT)
    s.text(358, 207, "waits", F, "middle", fill=MUT)
    s.text(358, 277, "GPIO pin", F, "middle", fill=MUT)
    s.text(358, 67, "records", F, "middle", fill=MUT)
    # results
    s.lines(440, 384, ["Result (simulation, xsim):", "56 of 56 runs pass (8 x 7)", "72,086 instructions vs Spike",
                       "1,164 interrupts: 677 timer,", "487 external, 59 nested", "coverage 104 of 126 bins",
                       "UVM mutants: 8 of 9 killed"], F, weight="bold", gap=GAP + 2)
    s.save("vp_uvm.svg")


# ---------------------------------------------------------------- 4. coverage
def coverage():
    # doc/verification/02-random-and-coverage.md, section 3 (tests/random/logs/coverage_tables.txt)
    data = [("branch", 12, 9, 11, 10, 11), ("cache", 9, 9, 5, 5, 9), ("fwd", 52, 33, 40, 39, 45),
            ("stall", 33, 23, 17, 22, 28), ("trap", 7, 5, 0, 5, 6), ("value", 54, 24, 36, 49, 50)]
    srcs = [("directed", SKY), ("ISA tests", ORANGE), ("random, 40 seeds", GREEN), ("all together", BLUE)]
    W, H = 760, 380
    s = Svg(W, H)
    x0, y0, ph = 58, 30, 240
    pw = W - x0 - 8
    for p in (0, 20, 40, 60, 80, 100):
        y = y0 + ph - ph * p / 100
        s.items.append(f'<line x1="{x0}" y1="{y}" x2="{x0 + pw}" y2="{y}" stroke="#e2e2de" stroke-width="1"/>')
        s.text(x0 - 6, y + 5, f"{p}%", F, "end", fill=MUT)
    y80 = y0 + ph - ph * 0.8
    s.items.append(f'<line x1="{x0}" y1="{y80}" x2="{x0 + pw}" y2="{y80}" stroke="{VERM}" stroke-width="1.6" '
                   'stroke-dasharray="6,4"/>')
    s.text(x0 + pw, 16, "dashed line: V2 sign-off, 80% of cells (all sources)", F, "end", fill=VERM)
    gw = pw / len(data)
    bw = (gw - 18) / 4
    for gi, (name, tot, *vals) in enumerate(data):
        gx = x0 + gi * gw + 9
        for si, v in enumerate(vals):
            h = ph * v / tot
            x = gx + si * bw
            s.items.append(f'<rect x="{x + 1}" y="{y0 + ph - h}" width="{bw - 2}" height="{h}" fill="{srcs[si][1]}"/>')
        s.text(gx + 2 * bw, y0 + ph + 20, name, FB, "middle", "bold")
        s.text(gx + 2 * bw, y0 + ph + 39, f"all {vals[3]}/{tot}", F, "middle")
    s.items.append(f'<line x1="{x0}" y1="{y0 + ph}" x2="{x0 + pw}" y2="{y0 + ph}" stroke="{INK}" stroke-width="1"/>')
    lx = x0
    for lab, c in srcs:
        s.rect(lx, y0 + ph + 56, 15, 15, fill=c, stroke=c, sw=0, rx=2)
        s.text(lx + 21, y0 + ph + 69, lab, F)
        lx += 44 + len(lab) * 7.6
    s.save("vp_coverage.svg")


# ---------------------------------------------------------------- 5. bugs
def bugs():
    rows = [("Testbench review (pass 1)", 4, "one is firmware", INK),
            ("ISA tests in lockstep with Spike", 15, "", BLUE),
            ("Pipeline-trace review (I-cache)", 1, "", MUT),
            ("Writing the QEMU model", 1, "", MUT),
            ("Formal: riscv-formal, SVA (V1)", 2, "", PINK),
            ("Random streams (V2)", 1, "", GREEN),
            ("Unit benches (V3)", 2, "", SKY),
            ("UVM environment (V4)", 0, "no RTL bug found", ORANGE),
            ("Board soak", 1, "", VERM),
            ("Counter rework, exact reads (Fmax)", 1, "", ORANGE)]
    W, top, rh = 760, 6, 34
    s = Svg(W, top + rh * len(rows) + 4)
    x0, unit = 290, 24
    for i, (name, n, note, c) in enumerate(rows):
        y = top + i * rh
        s.text(x0 - 10, y + 20, name, FB, "end", "bold")
        if n:
            s.items.append(f'<rect x="{x0}" y="{y + 4}" width="{n * unit}" height="{rh - 10}" rx="3" fill="{c}"/>')
        s.text(x0 + n * unit + 8, y + 21, f"{n}" + (f"  ({note})" if note else ""), FB)
    s.save("vp_bugs.svg")


if __name__ == "__main__":
    layers()
    lockstep()
    uvm()
    coverage()
    bugs()
