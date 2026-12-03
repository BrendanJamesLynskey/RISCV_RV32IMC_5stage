#!/usr/bin/env python3
"""Make the figures of the Requirements Specification (BRV32P-RS).

  python3 doc/formal/fig/make_rs_figs.py

writes, beside this script:

  rs_context.svg      context diagram: the core, the SoC, the board, the host, the toolchains and the
                      reference models the requirements are checked against (drawn from README.md and
                      doc/specification.md; structure, not a measurement)
  rs_compliance.svg   requirement status per area, counted from the status column of the requirement
                      tables in doc/specification.md at the time the script runs

Python standard library only. Style: white background, text #141414, Okabe-Ito colours, Arial/Helvetica.
The status counts are also printed, so the table in BRV32P-RS.md can be checked against them.
"""
import collections, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
SPEC = os.path.join(ROOT, "doc", "specification.md")

INK = "#141414"
MUT = "#55554f"
BLUE, GREEN, VERM, ORANGE, SKY, PINK = "#0072B2", "#009E73", "#D55E00", "#E69F00", "#56B4E9", "#CC79A7"
FONT = "Arial, Helvetica, sans-serif"

# Area prefix -> name, in the order of the specification.
AREAS = [("ISA", "ISA and compliance"), ("UA", "Micro-architecture"), ("PERF", "Standard benchmarks"),
         ("EXT", "Extensions"),
         ("MEM", "Memory system and bus"), ("INT", "Interrupts, CSRs, counters"), ("FPGA", "FPGA implementation"),
         ("ASIC", "ASIC estimate"), ("SW", "Software"), ("SEC", "Security and demonstrations"),
         ("VS", "Voltage sensor"), ("TH", "In-FPGA test harness"), ("VER", "Verification")]
STATUSES = [("Met", GREEN), ("Partly met", ORANGE), ("Not met", VERM), ("Pending", SKY)]


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def count_status():
    """Status per area from the requirement tables (everything before the traceability section)."""
    counts = collections.OrderedDict((a, collections.Counter()) for a, _ in AREAS)
    with open(SPEC, encoding="utf-8") as f:
        for ln in f:
            if ln.startswith("## Traceability"):
                break
            m = re.match(r"^\| REQ-([A-Z]+)-\d+ \|.*\| ([^|]+) \|\s*$", ln)
            if not m:
                continue
            area, status = m.group(1), m.group(2).strip()
            if status.startswith("Met"):          # "Met (as scoped)" counts as Met
                status = "Met"
            if status not in dict(STATUSES):
                raise SystemExit(f"unknown status {status!r} in: {ln.strip()}")
            counts[area][status] += 1
    return counts


def text(x, y, s, size=15, anchor="start", weight="normal", fill=INK, style=""):
    st = f' font-style="{style}"' if style else ""
    return (f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" text-anchor="{anchor}" '
            f'font-weight="{weight}" fill="{fill}"{st}>{esc(s)}</text>')


def svg(w, h, body, title):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" '
            f'role="img" aria-label="{esc(title)}">\n<rect width="{w}" height="{h}" fill="#ffffff"/>\n'
            + "\n".join(body) + "\n</svg>\n")


def compliance(counts):
    W, left, right, top, row = 800, 230, 70, 62, 34
    H = top + row * len(AREAS) + 92
    scale = (W - left - right) / max(sum(c.values()) for c in counts.values())
    b = [text(16, 26, "Requirement status by area (74 requirements)".replace(
        "74", str(sum(sum(c.values()) for c in counts.values()))), 17, weight="bold")]
    # legend
    lx = left
    for name, col in STATUSES:
        b.append(f'<rect x="{lx}" y="38" width="14" height="14" fill="{col}"/>')
        b.append(text(lx + 20, 50, name, 14))
        lx += 34 + 8 * len(name) + 20
    # grid
    mx = max(sum(c.values()) for c in counts.values())
    for v in range(0, mx + 1, 5):
        x = left + v * scale
        b.append(f'<line x1="{x:.1f}" y1="{top - 4}" x2="{x:.1f}" y2="{top + row * len(AREAS)}" stroke="#d8d8d3" stroke-width="1"/>')
        b.append(text(round(x, 1), top + row * len(AREAS) + 18, str(v), 13, "middle", fill=MUT))
    b.append(text(left + (W - left - right) / 2, top + row * len(AREAS) + 38, "number of requirements", 14, "middle", fill=MUT))
    for i, (a, name) in enumerate(AREAS):
        y = top + i * row
        b.append(text(left - 10, y + 21, f"{name} ({a})", 14, "end"))
        x = left
        for st, col in STATUSES:
            n = counts[a][st]
            if not n:
                continue
            wbar = n * scale
            b.append(f'<rect x="{x:.1f}" y="{y + 5}" width="{wbar:.1f}" height="{row - 10}" fill="{col}" stroke="#ffffff" stroke-width="1"/>')
            if wbar >= 14:
                b.append(text(round(x + wbar / 2, 1), y + 22, str(n), 13, "middle",
                              fill="#ffffff" if col in (GREEN, VERM, BLUE) else INK, weight="bold"))
            x += wbar
        b.append(text(round(x + 6, 1), y + 22, str(sum(counts[a].values())), 13, fill=MUT))
    b.append(text(16, H - 14, "Source: status column of the requirement tables in doc/specification.md, counted by "
                  "make_rs_figs.py. A count of statuses, not a measurement.", 12.5, fill=MUT))
    return svg(W, H, b, "Requirement status by area")


def box(x, y, w, h, fill, stroke, rx=6, dash=False):
    d = ' stroke-dasharray="6 4"' if dash else ""
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" stroke="{stroke}" stroke-width="1.6"{d}/>'


def lines(x, y, items, size=14, gap=18, anchor="start", fill=INK):
    return [text(x, y + i * gap, s, size, anchor, fill=fill) for i, s in enumerate(items)]


def arrow(x1, y1, x2, y2, col=INK, both=False):
    mk = ' marker-end="url(#ah)"' + (' marker-start="url(#ah)"' if both else "")
    return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{col}" stroke-width="1.6"{mk}/>'


def context():
    W, H = 800, 640
    b = ['<defs><marker id="ah" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" '
         f'orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{INK}"/></marker></defs>']
    # Board (outer), SoC, core
    b.append(box(200, 70, 400, 400, "#f4f8fb", BLUE))
    b.append(text(212, 92, "Nexys A7-100T board (Artix-7 xc7a100t), SoC at 50 MHz", 14, weight="bold", fill=BLUE))
    b.append(box(214, 104, 372, 280, "#ffffff", INK))
    b.append(text(230, 126, "BRV32P SoC (Verilog-2001, rtl/)", 14, weight="bold"))
    b.append(box(228, 138, 172, 132, "#e9f5f1", GREEN))
    b.append(text(240, 160, "BRV32P core", 15, weight="bold", fill=GREEN))
    b += lines(240, 182, ["RV32IMACB, 5 stages", "Zk*, Xbrvdsp, GF, mod-q", "M-mode CSRs, counters",
                          "2 KB I- and D-cache"], 13.5, 21)
    b.append(box(410, 138, 166, 132, "#ffffff", MUT))
    b += lines(420, 160, ["AXI4-Lite fabric", "32 KB SRAM", "GPIO, UART, timer", "Zkr entropy source",
                          "boot ROM, fuse block"], 13.5, 21)
    b.append(box(228, 282, 348, 88, "#ffffff", MUT, dash=True))
    b += lines(240, 304, ["Build options: test harness, VGA dashboard,", "microphone and STFT path, voltage sensor",
                          "(each has its own requirements)"], 13.5, 21)
    b += lines(218, 408, ["Board I/O: switches, buttons, LEDs, display,", "VGA, PDM microphone, USB-UART, JTAG"], 13.5, 20)
    # Host PC (right)
    b.append(box(624, 150, 160, 158, "#ffffff", PINK))
    b.append(text(636, 172, "Host PC", 15, weight="bold", fill=PINK))
    b += lines(636, 194, ["loader, soak.py", "KEM host", "harness client", "frame grabber"], 13.5, 21)
    b.append(arrow(600, 230, 622, 230, both=True))
    b.append(text(704, 326, "UART, JTAG, VGA", 13, "middle", fill=MUT))
    # Toolchains (left)
    b.append(box(16, 70, 166, 238, "#ffffff", ORANGE))
    b.append(text(28, 92, "Toolchains", 15, weight="bold", fill="#9a5f00"))
    b += lines(28, 116, ["riscv64-unknown-elf-gcc", "Icarus, Verilator", "Vivado 2025.2 (synth,", "  P&R, xsim, power)",
                         "OpenROAD flow:", "  sky130, ASAP7", "sby, riscv-formal", "cocotb, pyuvm"], 13.5, 23)
    b.append(arrow(182, 190, 216, 190))
    b.append(text(99, 326, "build, implement, prove", 13, "middle", fill=MUT))
    # ASIC estimate (left bottom)
    b.append(box(16, 352, 166, 118, "#ffffff", ORANGE, dash=True))
    b.append(text(28, 374, "ASIC estimate", 15, weight="bold", fill="#9a5f00"))
    b += lines(28, 398, ["same core RTL,", "routed on two open", "process kits (tool", "estimate, no silicon)"], 13.5, 20)
    # Reference models (bottom)
    b.append(box(16, 500, 768, 126, "#ffffff", INK))
    b.append(text(28, 522, "Reference models: what the requirements compare the core with", 15, weight="bold"))
    cols = [(28, ["Spike ISA simulator", "lockstep, every retired", "instruction (with C, A,", "Zk, Xbrvdsp models)"]),
            (228, ["QEMU model of the SoC", "same ELF, same result", "(FreeRTOS, programs)"]),
            (424, ["ML-KEM-512 model", "checked on NIST ACVP", "vectors (byte for byte)"]),
            (614, ["Python models", "unit benches,", "predictor, counters,", "power (toggle) model"])]
    for x, items in cols:
        b += lines(x, 546, items, 13.5, 19)
    b.append(arrow(400, 472, 400, 498, both=True))
    b.append(text(410, 490, "compared against", 13, fill=MUT))
    b.append(text(16, 30, "BRV32P in context: what the requirements apply to and what they are checked against", 16, weight="bold"))
    b.append(text(16, 52, "Drawn from README.md and doc/specification.md; structure only, no measured values.", 13, fill=MUT))
    return svg(W, H, b, "BRV32P context diagram")


def main():
    counts = count_status()
    with open(os.path.join(HERE, "rs_compliance.svg"), "w", encoding="utf-8") as f:
        f.write(compliance(counts))
    with open(os.path.join(HERE, "rs_context.svg"), "w", encoding="utf-8") as f:
        f.write(context())
    tot = collections.Counter()
    for a, _ in AREAS:
        c = counts[a]
        tot.update(c)
        print(f"{a:5s} " + " ".join(f"{s}={c[s]}" for s, _ in STATUSES) + f" total={sum(c.values())}")
    print("ALL   " + " ".join(f"{s}={tot[s]}" for s, _ in STATUSES) + f" total={sum(tot.values())}")


if __name__ == "__main__":
    main()
