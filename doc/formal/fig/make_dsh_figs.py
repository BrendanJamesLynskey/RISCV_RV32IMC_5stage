#!/usr/bin/env python3
"""Make the figures of the BRV32P Datasheet (doc/formal/BRV32P-DSH.md).

  python3 doc/formal/fig/make_dsh_figs.py

Writes, next to this script:

  dsh_block.svg     SoC block diagram (drawn here; structure from rtl/brv32p_soc.v and rtl/core/)
  dsh_pipeline.svg  the five stages, the units in each, forwarding and redirect paths
  dsh_cpi.svg       CPI by cause            <- table after <!-- data:cpi --> in BRV32P-DSH.md
  dsh_cycles.svg    plain vs extension cycles <- table after <!-- data:cycles -->
  dsh_speedup.svg   speed-ups                 <- the same table
  dsh_coremark.svg  CoreMark lost cycles by cause <- table after <!-- data:coremark -->

The charts read their numbers from the datasheet's own tables, so a chart cannot disagree with the table
printed above it. The script also checks the tables: each CPI row must equal 1 + the sum of its causes, and each
speed-up must equal plain cycles / extension cycles (to the printed precision); it exits 1 if not.
Needs matplotlib. Style: white background, #141414 text, Okabe-Ito colours, Arial/Helvetica, 9 pt or larger at
170 mm print width.
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
DOC = os.path.join(os.path.dirname(HERE), "BRV32P-DSH.md")

INK = "#141414"
BLUE, GREEN, VERM, ORANGE, SKY, PINK = "#0072B2", "#009E73", "#D55E00", "#E69F00", "#56B4E9", "#CC79A7"
GREY = "#8C8C8C"
FONT = "Arial, Helvetica, sans-serif"


# ── tables from the datasheet ────────────────────────────────────────────────
def table(name):
    lines = open(DOC, encoding="utf-8").read().split("\n")
    for i, ln in enumerate(lines):
        if ln.strip() == f"<!-- data:{name} -->":
            rows = []
            for ln2 in lines[i + 1:]:
                if not ln2.startswith("|"):
                    break
                rows.append([c.strip() for c in ln2.strip().strip("|").split("|")])
            head, body = rows[0], [r for r in rows[2:]]
            return head, body
    sys.exit(f"table marker data:{name} not found in {DOC}")


def num(s):
    s = s.replace(",", "").strip()
    return 0.0 if s in ("-", "") else float(s)


def check_tables():
    bad = []
    head, rows = table("cpi")
    for r in rows:
        cpi, causes = num(r[3]), [num(x) for x in r[4:]]
        if abs(1 + sum(causes) - cpi) > 0.006:
            bad.append(f"cpi row {r[0]}: 1 + {sum(causes):.3f} != {cpi}")
        if abs(num(r[2]) / num(r[1]) - cpi) > 0.0015:
            bad.append(f"cpi row {r[0]}: cycles/instrs {num(r[2]) / num(r[1]):.4f} != {cpi}")
    head, rows = table("cycles")
    for r in rows:
        s = num(r[2]) / num(r[4])
        if abs(s - num(r[6])) > 0.0051:
            bad.append(f"speed-up row {r[0]}: {s:.3f} != {r[6]}")
    if bad:
        sys.exit("table check failed:\n  " + "\n  ".join(bad))


# ── hand-drawn SVG helpers ───────────────────────────────────────────────────
def esc(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


class Svg:
    def __init__(self, w, h):
        self.w, self.h, self.out = w, h, []

    def rect(self, x, y, w, h, fill, stroke, sw=1.2, rx=3):
        self.out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" '
                        f'stroke="{stroke}" stroke-width="{sw}"/>')

    def text(self, x, y, s, size=13, anchor="middle", weight="normal", fill=INK, rotate=None):
        tr = f' transform="rotate({rotate} {x} {y})"' if rotate else ""
        self.out.append(f'<text x="{x}" y="{y}" font-size="{size}" text-anchor="{anchor}" '
                        f'font-weight="{weight}" fill="{fill}"{tr}>{esc(s)}</text>')

    def lines(self, x, y, items, size=13, lh=16, anchor="middle", weight="normal", fill=INK):
        for i, s in enumerate(items):
            self.text(x, y + i * lh, s, size, anchor, weight if i == 0 else "normal", fill)

    def box(self, x, y, w, h, items, fill, stroke, size=13, lh=16, bold_first=True):
        self.rect(x, y, w, h, fill, stroke)
        top = y + h / 2 - (len(items) - 1) * lh / 2 + size * 0.35
        self.lines(x + w / 2, top, items, size, lh, weight="bold" if bold_first else "normal")

    def path(self, d, stroke=INK, sw=1.4, arrow=True, dash=None):
        da = f' stroke-dasharray="{dash}"' if dash else ""
        mk = ' marker-end="url(#arr)"' if arrow else ""
        self.out.append(f'<path d="{d}" fill="none" stroke="{stroke}" stroke-width="{sw}"{da}{mk}/>')

    def save(self, name):
        head = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.w} {self.h}" '
                f'width="{self.w}" height="{self.h}" font-family="{FONT}">\n'
                '<defs><marker id="arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" '
                f'orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{INK}"/></marker></defs>\n'
                f'<rect width="{self.w}" height="{self.h}" fill="#ffffff"/>\n')
        with open(os.path.join(HERE, name), "w", encoding="utf-8") as f:
            f.write(head + "\n".join(self.out) + "\n</svg>\n")
        print("wrote", name)


L_BLUE, L_ORANGE, L_GREEN, L_SKY = "#E3EFF8", "#FCEFD9", "#DDF2EA", "#E6F3FB"


def block_diagram():
    s = Svg(690, 318)
    # core, left
    s.rect(10, 10, 420, 300, "#ffffff", INK, 1.6, 5)
    s.text(20, 30, "brv32p_core: RV32IMAC, Zk, Zkr, Xbrvdsp", 14, "start", "bold")
    for i, st in enumerate(["IF", "ID", "EX", "MEM", "WB"]):
        x = 20 + i * 81
        s.rect(x, 40, 73, 24, BLUE, BLUE)
        s.text(x + 36.5, 57, st, 13, weight="bold", fill="#ffffff")
        if i < 4:
            s.path(f"M{x + 73},52 L{x + 81},52")
    grid = [[["Branch predictor", "BTB 64, BHT 256"], ["Decoder", "RV32C expander"], ["Register file", "32 × 32 bit"]],
            [["ALU, M unit", "MUL 33×33, DIV"], ["Hazard unit", "forwarding"], ["CSRs, counters", "Zicntr, Zihpm"]],
            [["Zk unit", "Zbkb/c/x Zknh/e/d"], ["Zkr entropy", "health tests"], ["Xbrvdsp MAC", "40-bit acc"]],
            [["Xbrvdsp AGU", "and HW loop"], ["GF(2⁸) unit", "gfmul4"], ["mod-q unit", "ML-KEM NTT"]]]
    for r, row in enumerate(grid):
        for c, it in enumerate(row):
            ext = r >= 2
            s.box(20 + c * 136, 72 + r * 58, 128, 48, it, L_ORANGE if ext else L_BLUE, ORANGE if ext else BLUE)
    # memory side, right: core -> I-cache -> boot gate -> fabric; core -> D-cache -> fabric
    s.path("M430,62 L458,62")
    s.box(460, 42, 78, 40, ["I-cache", "2 KB 2-way"], L_GREEN, GREEN)
    s.path("M538,62 L546,62")
    s.box(548, 42, 66, 40, ["boot", "gate"], L_ORANGE, ORANGE, bold_first=False)
    s.path("M614,62 L622,62")
    s.path("M430,118 L458,118")
    s.box(460, 98, 154, 40, ["D-cache", "2 KB 2-way, WT"], L_GREEN, GREEN)
    s.path("M614,118 L622,118")
    s.rect(624, 42, 56, 108, L_GREEN, GREEN)
    s.text(648, 96, "AXI4-Lite", 13, weight="bold", rotate=-90)
    s.text(664, 96, "2 × 2", 13, rotate=-90)
    s.path("M636,150 L636,156 L512,156 L512,164")
    s.path("M668,150 L668,164")
    s.box(460, 166, 104, 34, ["SRAM", "32 KB"], L_GREEN, GREEN)
    s.box(576, 166, 104, 34, ["Peripheral", "bridge"], L_GREEN, GREEN)
    # peripherals either side of a spine
    s.path("M628,200 L628,206 L570,206 L570,301", arrow=False)
    left = [["GPIO", "+0x000"], ["UART", "+0x100"], ["Timer", "+0x200"], ["Fuse", "+0x300"]]
    right = [["Dash", "+0x400"], ["Ext 5–7", "+0x500"], ["Harness", "+0x800"]]
    for i, (n, o) in enumerate(left):
        y = 212 + i * 26
        s.rect(460, y, 104, 22, L_SKY, SKY)
        s.path(f"M564,{y + 11} L570,{y + 11}", arrow=False)
        s.text(512, y + 16, f"{n} {o}", 13)
    for i, (n, o) in enumerate(right):
        y = 212 + i * 26
        s.rect(576, y, 104, 22, L_SKY, SKY)
        s.path(f"M570,{y + 11} L576,{y + 11}", arrow=False)
        s.text(628, y + 16, f"{n} {o}", 13)
    # interrupts: GPIO, UART, timer back into the core
    for i in range(3):
        y = 223 + i * 26
        s.path(f"M460,{y} L432,{y}", stroke=VERM)
    s.text(445, 213, "irq", 13, fill=VERM)
    s.save("dsh_block.svg")


def pipeline_diagram():
    s = Svg(680, 340)
    xs = [10 + i * 134 for i in range(5)]
    units = [
        ["Next PC", "BTB, BHT lookup", "I-cache read,", "a cycle ahead", "RV32C aligner"],
        ["RV32C expander", "Decoder", "Register file", "(WB bypass)", "Hazard detection"],
        ["ALU", "Branch resolve", "Divider, 32 steps", "Zk, GF units", "AGU, loop unit", "mod-q stage 1"],
        ["D-cache access", "MUL 33×33", "MAC products,", "40-bit acc", "mod-q finish", "CSR read"],
        ["Register write", "Retire port", "minstret"],
    ]
    for i, st in enumerate(["IF", "ID", "EX", "MEM", "WB"]):
        s.rect(xs[i], 10, 120, 28, BLUE, BLUE)
        s.text(xs[i] + 60, 29, st, 14, weight="bold", fill="#ffffff")
        ext = {2: (3, 4, 5), 3: (2, 3, 4)}.get(i, ())
        s.rect(xs[i], 46, 120, 120, L_BLUE, BLUE)
        for j, u in enumerate(units[i]):
            s.text(xs[i] + 60, 66 + j * 18, u, 13, fill=ORANGE if j in ext else INK,
                   weight="bold" if j in ext else "normal")
        if i < 4:
            s.path(f"M{xs[i] + 120},24 L{xs[i + 1]},24")
    # forwarding: EX/MEM -> EX, MEM/WB -> EX; redirect EX -> IF
    s.path("M480,166 L480,190 L352,190 L352,168", stroke=BLUE)
    s.text(416, 206, "EX/MEM → EX", 13, fill=INK)
    s.path("M620,166 L620,226 L328,226 L328,168", stroke=GREEN)
    s.text(474, 242, "MEM/WB → EX (load, multiply, CSR results: 1 bubble)", 13, fill=INK)
    s.path("M300,166 L300,272 L70,272 L70,168", stroke=VERM)
    s.text(185, 290, "redirect: mispredict, trap, MRET, FENCE.I (3 bubbles)", 13, fill=INK)
    s.text(10, 322, "Orange: extension work in EX and MEM. acc.rd* straight after a MAC waits 2 cycles.",
           13, "start", fill=INK)
    s.save("dsh_pipeline.svg")


# ── charts ───────────────────────────────────────────────────────────────────
def mpl():
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    plt.rcParams.update({"font.family": "sans-serif", "font.sans-serif": ["Arial", "Helvetica", "Liberation Sans", "DejaVu Sans"],
                         "font.size": 9, "svg.fonttype": "none", "text.color": INK, "axes.labelcolor": INK,
                         "xtick.color": INK, "ytick.color": INK, "axes.edgecolor": "#555555",
                         "figure.facecolor": "white", "axes.facecolor": "white", "svg.hashsalt": "brv32p"})
    return plt


def save(fig, name):
    p = os.path.join(HERE, name)
    fig.savefig(p, format="svg", bbox_inches="tight", metadata={"Date": None})
    print("wrote", name)


def cpi_chart(plt):
    head, rows = table("cpi")
    causes = head[4:]
    cols = [BLUE, ORANGE, PINK, VERM, SKY, GREEN, GREY]
    rows = rows[::-1]
    fig, ax = plt.subplots(figsize=(6.7, 3.9))
    y = range(len(rows))
    left = [0.0] * len(rows)
    for k, c in enumerate(causes):
        vals = [num(r[4 + k]) for r in rows]
        ax.barh(y, vals, left=left, color=cols[k], label=c, height=0.7, edgecolor="white", linewidth=0.4)
        left = [a + b for a, b in zip(left, vals)]
    for i, r in enumerate(rows):
        ax.text(left[i] + 0.01, i, f"CPI {r[3]}", va="center", fontsize=9)
    ax.set_yticks(list(y))
    ax.set_yticklabels([r[0] for r in rows])
    ax.set_xlabel("stall cycles per instruction (CPI − 1)")
    ax.set_xlim(0, 0.95)
    ax.spines[["top", "right"]].set_visible(False)
    ax.legend(ncol=4, loc="lower center", bbox_to_anchor=(0.45, 1.0), frameon=False, fontsize=9)
    ax.grid(axis="x", color="#e2e2e2", linewidth=0.6)
    ax.set_axisbelow(True)
    save(fig, "dsh_cpi.svg")


def cycles_charts(plt):
    head, rows = table("cycles")
    rows = rows[::-1]
    labels = [r[0] for r in rows]
    plain = [num(r[2]) for r in rows]
    ext = [num(r[4]) for r in rows]
    fig, ax = plt.subplots(figsize=(6.7, 6.1))
    h = 0.42
    yp = [i + h / 2 for i in range(len(rows))]
    ye = [i - h / 2 for i in range(len(rows))]
    ax.barh(yp, plain, height=h, color=GREY, label="plain RV32IMC")
    ax.barh(ye, ext, height=h, color=BLUE, label="with the extension")
    for i in range(len(rows)):
        ax.text(plain[i] * 1.06, yp[i], f"{plain[i]:,.0f}", va="center", fontsize=9)
        ax.text(ext[i] * 1.06, ye[i], f"{ext[i]:,.0f}", va="center", fontsize=9)
    ax.set_xscale("log")
    ax.set_xlim(150, 6e6)
    ax.set_yticks(range(len(rows)))
    ax.set_yticklabels(labels)
    ax.set_xlabel("cycles (log scale)")
    ax.spines[["top", "right"]].set_visible(False)
    ax.legend(ncol=2, loc="lower center", bbox_to_anchor=(0.4, 1.0), frameon=False, fontsize=9)
    ax.grid(axis="x", color="#e2e2e2", linewidth=0.6, which="major")
    ax.set_axisbelow(True)
    save(fig, "dsh_cycles.svg")

    sp = [num(r[6]) for r in rows]
    fam = []
    for r in rows:
        e = r[5]
        fam.append(GREEN if e.startswith("Z") else (VERM if "mod q" in e else (ORANGE if "gfmul4" in e else BLUE)))
    fig, ax = plt.subplots(figsize=(6.7, 3.9))
    ax.barh(range(len(rows)), sp, color=fam, height=0.7)
    for i, v in enumerate(sp):
        ax.text(v + 0.15, i, f"{v:.2f}×", va="center", fontsize=9)
    ax.axvline(1, color=INK, linewidth=0.8)
    ax.set_yticks(range(len(rows)))
    ax.set_yticklabels(labels)
    ax.set_xlim(0, 16.5)
    ax.set_xlabel("speed-up (plain cycles / extension cycles)")
    ax.spines[["top", "right"]].set_visible(False)
    from matplotlib.patches import Patch
    ax.legend(handles=[Patch(color=BLUE, label="Xbrvdsp DSP (MAC, AGU, loop)"), Patch(color=ORANGE, label="Xbrvdsp gfmul4"),
                       Patch(color=VERM, label="Xbrvdsp mod q"), Patch(color=GREEN, label="ratified Zk")],
              loc="lower right", frameon=False, fontsize=9)
    ax.grid(axis="x", color="#e2e2e2", linewidth=0.6)
    ax.set_axisbelow(True)
    save(fig, "dsh_speedup.svg")


def coremark_chart(plt):
    head, rows = table("coremark")
    cols = [BLUE, ORANGE, PINK, VERM, SKY, GREEN, GREY]
    fig, ax = plt.subplots(figsize=(6.7, 2.7))
    for j, (name, y) in enumerate([(head[1].replace("`", ""), 1), (head[2].replace("`", ""), 0)]):
        left = 0.0
        for k, r in enumerate(rows):
            v = num(r[1 + j])
            ax.barh(y, v, left=left, color=cols[k], label=r[0] if j == 0 else None, height=0.6,
                    edgecolor="white", linewidth=0.4)
            left += v
        ax.text(left + 800, y, f"{int(left):,}", va="center", fontsize=9)
    ax.set_yticks([1, 0])
    ax.set_yticklabels([head[1].replace("`", ""), head[2].replace("`", "")])
    ax.set_xlabel("lost cycles per CoreMark iteration (cycles minus instructions)")
    ax.set_xlim(0, 100000)
    ax.xaxis.set_major_formatter(lambda v, _: f"{int(v):,}")
    ax.spines[["top", "right"]].set_visible(False)
    ax.legend(ncol=3, loc="lower center", bbox_to_anchor=(0.45, 1.0), frameon=False, fontsize=9)
    ax.grid(axis="x", color="#e2e2e2", linewidth=0.6)
    ax.set_axisbelow(True)
    save(fig, "dsh_coremark.svg")


def main():
    check_tables()
    block_diagram()
    pipeline_diagram()
    plt = mpl()
    cpi_chart(plt)
    cycles_charts(plt)
    coremark_chart(plt)


if __name__ == "__main__":
    main()
