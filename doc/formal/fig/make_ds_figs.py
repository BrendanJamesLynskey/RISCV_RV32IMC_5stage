#!/usr/bin/env python3
"""Make the figures of the Design Specification (BRV32P-DS).

  python3 doc/formal/fig/make_ds_figs.py

writes, beside this script:

  ds_soc.svg        SoC block diagram: core, caches, AXI4-Lite fabric, SRAM, bridge, peripherals, board-level blocks
                    (rtl/brv32p_soc.v, rtl/board/nexys_a7_top.v)
  ds_pipeline.svg   the pipeline stages IF1/IF2, ID, EX, MEM, WB with the forwarding, write-back and redirect paths
                    (rtl/core/brv32p_core.v, rtl/core/hazard_unit.v)
  ds_memmap.svg     the memory map and the peripheral window's slots (rtl/bus/axi_interconnect.v,
                    rtl/bus/axi_periph_bridge.v, rtl/bus/axi_sram.v)
  ds_encoding.svg   instruction formats and the allocation of the custom-0 and custom-1 opcodes (rtl/core/decoder.v,
                    doc/dsp_extension.md, doc/finite_fields.md, doc/lattice_crypto.md)
  ds_mq.svg         the mod-q unit's datapath across EX and MEM (rtl/core/mq_unit.v, rtl/core/mq_finish.v)
  ds_cache.svg      the organisation of the two caches (rtl/cache/icache.v, rtl/cache/dcache.v)

All six are drawn from the RTL: structure, not measurements. Python standard library only. Style: white
background, text #141414, Okabe-Ito colours, Arial/Helvetica. Every drawing is 1000 units wide (printed at about
170 mm), and no text is below 19 units (about 9 pt in print). The script warns when a label is likely to
overflow its box (a width estimate, not a font metric).
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))

INK = "#141414"
MUT = "#55554f"
BLUE, GREEN, VERM, ORANGE, SKY, PINK = "#0072B2", "#009E73", "#D55E00", "#E69F00", "#56B4E9", "#CC79A7"
GREY = "#8c8c86"
FONT = "Arial, Helvetica, sans-serif"
W = 1000
MIN_FONT = 19

# light tints of the Okabe-Ito colours, for fills
TINT = {BLUE: "#e3eff7", GREEN: "#e0f3ed", VERM: "#fbe9df", ORANGE: "#fcf1dc", SKY: "#e8f4fb", PINK: "#f7ebf2",
        GREY: "#f0f0ed", "white": "#ffffff"}

WARN = []


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def est(s, size, bold=False):
    """Rough rendered width of s in Arial (a mean advance of 0.53 em, 0.58 bold)."""
    return len(s) * size * (0.58 if bold else 0.53)


def text(x, y, s, size=MIN_FONT, anchor="start", weight="normal", fill=INK, rotate=None, family=FONT):
    assert size >= MIN_FONT, (s, size)
    rot = f' transform="rotate({rotate} {x} {y})"' if rotate is not None else ""
    return (f'<text x="{x}" y="{y}" font-family="{family}" font-size="{size}" text-anchor="{anchor}" '
            f'font-weight="{weight}" fill="{fill}"{rot}>{esc(s)}</text>')


def rect(x, y, w, h, stroke=INK, fill="#ffffff", rx=6, dash=None, sw=1.8):
    d = f' stroke-dasharray="{dash}"' if dash else ""
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" stroke="{stroke}" '
            f'stroke-width="{sw}"{d}/>')


def box(x, y, w, h, lines, stroke=INK, fill=None, size=MIN_FONT, bold_first=False, dash=None, align="middle",
        valign="middle", gap=None, sw=1.8):
    """A rectangle with lines of text, centred (or left-aligned) inside; warns on a likely overflow."""
    out = [rect(x, y, w, h, stroke, TINT.get(fill, fill) if fill else "#ffffff", dash=dash, sw=sw)]
    gap = gap or round(size * 1.25)
    n = len(lines)
    if valign == "middle":
        y0 = y + h / 2 - (n - 1) * gap / 2 + size * 0.35
    else:
        y0 = y + size + 8
    for i, s in enumerate(lines):
        b = bold_first and i == 0
        if est(s, size, b) > w - 12:
            WARN.append(f"overflow? '{s}' ({est(s, size, b):.0f} > {w - 12})")
        tx = x + w / 2 if align == "middle" else x + 10
        out.append(text(round(tx, 1), round(y0 + i * gap, 1), s, size, align, "bold" if b else "normal"))
    if y0 + (n - 1) * gap + 6 > y + h:
        WARN.append(f"vertical overflow? {lines}")
    return out


MARKERS = {INK: "ak", VERM: "av", ORANGE: "ao", GREEN: "ag", PINK: "ap", BLUE: "ab", SKY: "as", GREY: "ay"}


def defs():
    ms = []
    for col, mid in MARKERS.items():
        ms.append(f'<marker id="{mid}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" '
                  f'orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{col}"/></marker>')
    return "<defs>" + "".join(ms) + "</defs>"


def path(pts, col=INK, dash=None, sw=2.2, head=True, both=False):
    d = "M" + " L".join(f"{x},{y}" for x, y in pts)
    dd = f' stroke-dasharray="{dash}"' if dash else ""
    mk = (f' marker-end="url(#{MARKERS[col]})"' if head else "") + \
         (f' marker-start="url(#{MARKERS[col]})"' if both else "")
    return f'<path d="{d}" fill="none" stroke="{col}" stroke-width="{sw}"{dd}{mk}/>'


def arrow(x1, y1, x2, y2, col=INK, dash=None, sw=2.2, both=False):
    return path([(x1, y1), (x2, y2)], col, dash, sw, True, both)


def svg(h, body, title):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {h}" width="{W}" height="{h}" '
            f'role="img" aria-label="{esc(title)}">\n<rect width="{W}" height="{h}" fill="#ffffff"/>\n{defs()}\n'
            + "\n".join(body) + "\n</svg>\n")


# ─────────────────────────────────────────────────────────────────────────────
# Figure 1: the SoC
# ─────────────────────────────────────────────────────────────────────────────
def fig_soc():
    b = []
    # SoC boundary
    b.append(rect(15, 15, 765, 975, GREY, "#ffffff", dash="8 5"))
    b.append(text(30, 44, "brv32p_soc", 22, weight="bold"))
    b.append(text(170, 44, "one clock (clk); asynchronous active-low reset (rst_n)", 19, fill=MUT))
    # core
    b.append(rect(35, 62, 725, 350, BLUE, TINT[BLUE]))
    b.append(text(50, 90, "brv32p_core: in-order five-stage pipeline", 21, weight="bold"))
    b += box(50, 105, 225, 80, ["fetch (IF1, IF2),", "RVC alignment"], BLUE)
    b += box(285, 105, 225, 80, ["decode, register", "file, hazard unit"], BLUE)
    b += box(520, 105, 225, 80, ["branch predictor", "BTB 64, BHT 256"], BLUE)
    b += box(50, 197, 342, 80, ["execute (EX): ALU, divider,", "B, Zk, GF, AGU, loop, branch"], BLUE)
    b += box(403, 197, 342, 80, ["memory (MEM): multiply,", "mod-q finish, AMO, CSR, trap"], BLUE)
    for i, (l1, l2) in enumerate([("dsp_unit", "acc, 40 bits"), ("mq_unit", "mod q, 2 lanes"),
                                  ("csr, counters,", "perf_events"), ("zkr_entropy", "seed CSR")]):
        b += box(50 + i * 175, 290, 170, 105, [l1, l2], BLUE)
    # core to caches
    b.append(arrow(205, 412, 205, 462, BLUE, both=True))
    b.append(text(215, 444, "imem", 19))
    b.append(arrow(585, 412, 585, 462, BLUE, both=True))
    b.append(text(595, 444, "dmem", 19))
    # caches
    b += box(35, 462, 345, 128, ["icache", "2 KB, 2-way, 16-byte lines,", "block RAM read a cycle", "ahead (IF1, IF2)"],
             SKY, SKY, bold_first=True)
    b += box(415, 462, 345, 128, ["dcache", "2 KB, 2-way, write-through,", "one-entry write buffer,", "peripheral window uncached"],
             SKY, SKY, bold_first=True)
    # gate
    b += box(35, 615, 345, 50, ["secboot_gate (SECBOOT_GATE = 1)"], PINK, dash="7 4")
    b.append(arrow(205, 590, 205, 615, INK))
    b.append(arrow(205, 665, 205, 692, INK))
    b.append(arrow(585, 590, 585, 692, INK, both=True))
    b.append(text(595, 640, "M1 (read, write)", 19))
    b.append(text(215, 685, "M0 (read)", 19))
    # interconnect
    b += box(35, 692, 725, 100, ["axi_interconnect (AXI4-Lite, single beat)", "fixed priority: M1 write > M1 read > M0 read;",
                                  "one transaction at a time"], ORANGE, ORANGE, bold_first=True)
    b.append(arrow(185, 792, 185, 838, INK, both=True))
    b.append(text(195, 822, "S0: addr[31:28] ≠ 2", 19))
    b.append(arrow(560, 792, 560, 838, INK, both=True))
    b.append(text(570, 822, "S1: addr[31:28] = 2", 19))
    # SRAM and bridge
    b += box(35, 838, 300, 135, ["axi_sram", "MEM_DEPTH words,", "block RAM; 32 KB in", "the SoC, 128 KB on board"],
             GREEN, GREEN, bold_first=True)
    b += box(375, 838, 385, 50, ["axi_periph_bridge, slot = addr[11:8]"], ORANGE, ORANGE)
    for i, (n, s) in enumerate([("gpio", "slot 0"), ("uart", "slot 1"), ("timer", "slot 2"), ("fuse", "slot 3")]):
        x = 375 + i * 98
        b.append(arrow(x + 44, 888, x + 44, 908, INK, both=True))
        b += box(x, 908, 92, 65, [n, s], PINK, PINK)
    # interrupt lines: from the gpio, uart and timer boxes to the core
    for i in range(3):
        x = 375 + i * 98 + 70
        b.append(path([(x, 973), (x, 982)], VERM, "6 4", head=False))
    b.append(path([(445, 982), (770, 982), (770, 380), (760, 380)], VERM, "6 4"))
    # board column
    b.append(text(812, 44, "nexys_a7_top", 21, weight="bold"))
    b.append(text(812, 70, "(board level)", 19, fill=MUT))
    col = [
        (90, 110, ["board_clk:", "MMCM 100 to", "50 MHz, reset", "synchroniser"], None),
        (220, 110, ["vga_dash,", "dash_core", "(74.25 MHz", "pixel clock)"], 300),
        (350, 110, ["switches,", "buttons, LEDs,", "7-segment,", "UART pins"], 450),
        (480, 110, ["RGB LEDs:", "boot_status", "from the fuse", "block"], 945),
        (610, 110, ["STFT blocks", "(STFT = 1):", "slots 5 to 7"], 860),
        (740, 110, ["test_harness", "(HARNESS_EN", "= 1): slot 8"], 870),
    ]
    for y, h, lines, _ in col:
        b += box(815, y, 172, h, lines, GREY, GREY, size=19)
    b.append(arrow(815, 145, 780, 145, INK))          # clock and reset into the SoC
    for y in (275, 405, 535, 665, 795):
        b.append(arrow(780, y, 815, y, INK, both=(y in (405, 665, 795))))
    # legend
    b.append(path([(30, 1012), (80, 1012)], VERM, "6 4", head=False))
    b.append(text(90, 1018, "interrupt lines: timer_irq, and gpio_irq | uart_irq as ext_irq", 19))
    b.append(text(30, 1046, "Structure from rtl/brv32p_soc.v and rtl/board/nexys_a7_top.v; not a measurement.", 19,
                  fill=MUT))
    return svg(1060, b, "BRV32P SoC block diagram")


# ─────────────────────────────────────────────────────────────────────────────
# Figure 2: the pipeline with forwarding
# ─────────────────────────────────────────────────────────────────────────────
def fig_pipeline():
    b = []
    names = ["IF1", "IF2", "ID", "EX", "MEM", "WB"]
    cw, gap, x0 = 138, 28, 16
    xs = [x0 + i * (cw + gap) for i in range(6)]
    ctop = 150                        # top of the stage columns
    top = ctop + 38                   # first box
    cols = {
        "IF1": [["I-cache", "BRAM read"], ["next-PC mux", "(pc_if)"]],
        "IF2": [["tag compare,", "way select"], ["align, RVC", "expand"], ["BTB / BHT", "lookup"]],
        "ID": [["decoder"], ["hazard unit"], ["registers,", "2 read ports"]],
        "EX": [["forwarding", "muxes A, B"], ["ALU, B, Zk, GF,", "AGU, acc.rd"], ["divider", "(33 cycles)"],
               ["branch, loop", "resolve"]],
        "MEM": [["D-cache", "access"], ["multiply", "33 × 33"], ["mod q, MAC", "products"], ["CSR, AMO,", "trap entry"]],
        "WB": [["result mux"], ["register", "write"]],
    }
    colour = {"IF1": SKY, "IF2": SKY, "ID": BLUE, "EX": BLUE, "MEM": GREEN, "WB": GREEN}
    pos = {}
    cbot = top + 4 * 85 + 5           # bottom of the stage columns
    for i, n in enumerate(names):
        x = xs[i]
        b.append(text(x + cw / 2, 32, n, 22, "middle", "bold"))
        b.append(rect(x - 6, ctop, cw + 12, cbot - ctop, colour[n], TINT[colour[n]], rx=8, sw=1.2))
        for j, lines in enumerate(cols[n]):
            y = top + j * 85
            b += box(x, y, cw, 68, lines, colour[n])
            pos[(n, j)] = (x, y)
    # pipeline registers; between IF1 and IF2 it is the I-cache's block-RAM output register
    regs = [("BRAM reg", 0), ("IF/ID", 1), ("ID/EX", 2), ("EX/MEM", 3), ("MEM/WB", 4)]
    rmid = {}
    for name, i in regs:
        rx = xs[i] + cw + gap / 2 - 6
        rmid[name] = rx + 6
        b.append(rect(rx, ctop + 5, 12, cbot - ctop - 10, INK, "#d9d9d4" if i else "#ffffff", rx=2,
                      dash="5 4" if i == 0 else None, sw=1.4))
        if i:
            b.append(text(rx + 6, 32, name, 19, "middle", "bold"))
    b.append(text(xs[0] + cw + gap / 2, cbot + 26, "BRAM output register", 19, "start", fill=MUT))
    # flow arrows along the top row
    for i in range(5):
        b.append(arrow(xs[i] + cw, top + 34, xs[i + 1], top + 34, INK, sw=1.8))
    # forwarding into the EX muxes, over the top of the columns
    ex_x, ex_y = pos[("EX", 0)]
    la, lb = 104, 70                  # lanes: EX/MEM (lower), MEM/WB (upper)
    em = rmid["EX/MEM"]
    b.append(path([(em, ctop + 5), (em, la), (ex_x + 100, la), (ex_x + 100, ex_y)], VERM))
    b.append(text(xs[4], la + 24, "FWD_EX_MEM: ex_result_mem", 19, fill=VERM))
    wbx = xs[5] + cw - 15
    b.append(path([(wbx, ctop), (wbx, lb), (ex_x + 40, lb), (ex_x + 40, ex_y)], VERM))
    b.append(text(ex_x + 28, lb + 6, "FWD_MEM_WB: the write-back value", 19, "end", fill=VERM))
    # write-back into the register file (a read in ID sees a write in WB in the same cycle)
    rf_x, rf_y = pos[("ID", 2)]
    yw = cbot + 60
    b.append(path([(xs[5] + cw / 2, cbot), (xs[5] + cw / 2, yw), (rf_x + cw / 2, yw), (rf_x + cw / 2, rf_y + 68)], GREEN))
    b.append(text(rf_x + cw / 2 + 12, yw - 10, "register write", 19, fill=GREEN))
    # redirects to the next-PC mux
    nx, ny = pos[("IF1", 1)]
    b.append(arrow(nx + cw / 2, ny, nx + cw / 2, ny - 17, INK, sw=1.8))
    br_x, br_y = pos[("EX", 3)]
    tr_x, tr_y = pos[("MEM", 3)]
    yr = cbot + 115
    b.append(path([(tr_x + cw / 2, tr_y + 68), (tr_x + cw / 2, yr), (nx + 40, yr), (nx + 40, ny + 68)], ORANGE, "9 5"))
    b.append(path([(br_x + cw / 2, br_y + 68), (br_x + cw / 2, yr)], ORANGE, "9 5", head=False))
    b.append(text(nx + 55, yr + 28, "redirect: mispredict, MRET, FENCE.I (EX); trap (MEM)", 19, fill=ORANGE))
    # hazard unit: hold IF/ID, bubble into ID/EX
    hz_x, hz_y = pos[("ID", 1)]
    b.append(path([(hz_x, hz_y + 34), (rmid["IF/ID"], hz_y + 34)], PINK, "3 4"))
    b.append(path([(hz_x + cw, hz_y + 34), (rmid["ID/EX"], hz_y + 34)], PINK, "3 4"))
    # legend
    ly = yr + 78
    for i, (col, dash, label) in enumerate([(VERM, None, "forwarding into EX"), (GREEN, None, "register write-back"),
                                            (ORANGE, "9 5", "redirect to fetch"), (PINK, "3 4", "stall and bubble")]):
        x = 20 + i * 245
        b.append(path([(x, ly), (x + 45, ly)], col, dash, head=False))
        b.append(text(x + 55, ly + 7, label, 19))
    b.append(text(20, ly + 42, "Structure from rtl/core/brv32p_core.v and rtl/core/hazard_unit.v; not a measurement.",
                  19, fill=MUT))
    return svg(ly + 60, b, "BRV32P pipeline and forwarding")


# ─────────────────────────────────────────────────────────────────────────────
# Figure 3: the memory map
# ─────────────────────────────────────────────────────────────────────────────
def fig_memmap():
    b = []
    cx, cw = 210, 230
    regions = [
        (60, 230, GREEN, ["SRAM (axi_sram):", "address bits above", "the array ignored"], "0x0000_0000"),
        (230, 400, ORANGE, ["peripheral window", "uncached, through", "the bridge"], "0x2000_0000"),
        (400, 660, GREEN, ["SRAM aliases (every", "address outside", "the window)"], "0x3000_0000"),
    ]
    b.append(text(cx + cw / 2, 40, "4 GB address space (not to scale)", 19, "middle", "bold"))
    for y0, y1, col, lines, addr in regions:
        b += box(cx, y0, cw, y1 - y0, lines, col, col, valign="top" if y0 == 400 else "middle")
        b.append(text(cx - 12, y0 + 7, addr, 19, "end"))
    b.append(text(cx - 12, 667, "0xFFFF_FFFF", 19, "end"))
    # secure-boot image band
    b.append(rect(cx + 8, 545, cw - 16, 70, PINK, TINT[PINK], rx=3, dash="6 3"))
    b.append(text(cx + cw / 2, 572, "secure-boot build:", 19, "middle"))
    b.append(text(cx + cw / 2, 598, "image at 0x8000_0000", 19, "middle"))
    b.append(text(cx - 12, 552, "0x8000_0000", 19, "end"))
    # zoom of the peripheral window
    zx, zw, zy, rh = 560, 425, 60, 52
    slots = [("+0x000", "slot 0: GPIO", PINK), ("+0x100", "slot 1: UART", PINK), ("+0x200", "slot 2: timer", PINK),
             ("+0x300", "slot 3: secure-boot fuse", PINK), ("+0x400", "slot 4: dashboard text (W)", GREY),
             ("+0x500", "slot 5: extension (STFT)", GREY), ("+0x600", "slot 6: extension", GREY),
             ("+0x700", "slot 7: extension", GREY), ("+0x800", "slot 8: test harness", SKY),
             ("+0x900..F00", "alias of slot 0", "white")]
    b.append(text(zx + zw / 2, 40, "Peripheral window, bits [11:8]", 19, "middle", "bold"))
    for i, (off, name, col) in enumerate(slots):
        y = zy + i * rh
        b.append(rect(zx, y, zw, rh, ORANGE, TINT.get(col, "#ffffff"), rx=0, sw=1.2))
        b.append(text(zx + 10, y + 33, off, 19))
        b.append(text(zx + 140, y + 33, name, 19))
    b.append(path([(cx + cw, 230), (zx, zy)], GREY, "4 4", head=False, sw=1.4))
    b.append(path([(cx + cw, 400), (zx, zy + 10 * rh)], GREY, "4 4", head=False, sw=1.4))
    ny = zy + 10 * rh + 32
    for i, s in enumerate(["Bits [27:12] are ignored (partial decode);",
                           "bits [7:0] address the registers; each",
                           "slot is 256 bytes. Slots 4 to 8 leave",
                           "the SoC as ports to board-level blocks."]):
        b.append(text(zx, ny + i * 27, s, 19))
    b.append(text(20, 740, "SRAM size: MEM_DEPTH words, 8192 (32 KB) in the SoC by default, 32768 (128 KB) on the board.",
                  19, fill=MUT))
    b.append(text(20, 768, "From rtl/bus/axi_interconnect.v, axi_periph_bridge.v, axi_sram.v; not a measurement.", 19,
                  fill=MUT))
    return svg(785, b, "BRV32P memory map")


# ─────────────────────────────────────────────────────────────────────────────
# Figure 4: instruction formats and the custom opcodes
# ─────────────────────────────────────────────────────────────────────────────
def fig_encoding():
    b = []
    x0, x1 = 60, 940
    pb = (x1 - x0) / 32

    def bx(bit):                      # left edge of bit `bit` (31 at the left)
        return x0 + (31 - bit) * pb

    def fmt(y, label, fields):
        b.append(text(x0 - 8, y + 33, label, 19, "end", "bold"))
        for hi, lo, name, col in fields:
            x = bx(hi)
            w = (hi - lo + 1) * pb
            b.append(rect(round(x, 1), y, round(w, 1), 50, col, TINT[col], rx=0, sw=1.4))
            b.append(text(round(x + w / 2, 1), y + 32, name, 19, "middle"))
        for hi, lo, _, _ in fields:
            b.append(text(round(bx(hi) + 3, 1), y - 6, str(hi), 19, "start", fill=MUT))
            if hi != lo:
                b.append(text(round(bx(lo) + pb - 3, 1), y - 6, str(lo), 19, "end", fill=MUT))

    b.append(text(20, 30, "Formats used by the custom instructions (bit 31 at the left)", 21, weight="bold"))
    fmt(65, "R", [(31, 25, "funct7", ORANGE), (24, 20, "rs2", SKY), (19, 15, "rs1", SKY), (14, 12, "funct3", ORANGE),
                  (11, 7, "rd", SKY), (6, 0, "opcode", BLUE)])
    fmt(150, "I", [(31, 20, "imm[11:0]", GREEN), (19, 15, "rs1", SKY), (14, 12, "funct3", ORANGE),
                   (11, 7, "rd", SKY), (6, 0, "opcode", BLUE)])

    def grid(y, title, cells, ch):
        b.append(text(20, y, title, 21, weight="bold"))
        cw, gx = 232, 10
        for k, (f3, lines, col) in enumerate(cells):
            r, c = divmod(k, 4)
            x = 20 + c * (cw + gx)
            yy = y + 15 + r * (ch + gx)
            b.extend(box(x, yy, cw, ch, [f"funct3 {f3}"] + lines, col, col, bold_first=True, valign="top", gap=24))
        return y + 15 + 2 * (ch + gx)

    c0 = [("000", ["mac, dmac, msu,", "acc.set, acc.seth;", "funct7[6] = 1: .lp"], BLUE),
          ("001", ["acc.rd"], BLUE), ("010", ["acc.rdh"], BLUE), ("011", ["acc.rdl, acc.rdx"], BLUE),
          ("100", ["sadd, ssub,", "radd16, rsub16,", "pk16"], BLUE),
          ("101", ["gfmul4, gf.cfg,", "gf.rd"], PINK),
          ("110", ["mqmul2, mqadd2,", "mqsub2, ctadd2,", "ctsub2, gsmul2,", "mq.cfg/zeta/rd/rdz"], VERM),
          ("111", ["reserved:", "illegal instruction"], GREY)]
    y = grid(265, "custom-0, opcode 0001011 (R type): accumulator, packed, GF(2⁸), mod q", c0, 140)
    c1 = [("000 (R)", ["ar.set, ar.cfg,", "ar.mode (rd = N);", "lp.set, lp.sets"], GREEN),
          ("001 (I)", ["lh.a rd, arN"], GREEN), ("010 (I)", ["lw.a rd, arN"], GREEN),
          ("011 (I)", ["ar.rd/rds/rdm,", "lp.rd/rds (by imm)"], GREEN),
          ("100", ["reserved:", "illegal instruction"], GREY), ("101 (I)", ["lhu.a rd, arN"], GREEN),
          ("110 (I)", ["lp.setup rs1"], ORANGE), ("111", ["lp.end"], ORANGE)]
    y = grid(y + 35, "custom-1, opcode 0101011: address generators and the hardware loop", c1, 115)
    lg = y + 30
    for i, (col, label) in enumerate([(BLUE, "dsp_unit"), (PINK, "gf_unit"), (VERM, "mq_unit"), (GREEN, "agu"),
                                      (ORANGE, "loop_unit"), (GREY, "illegal")]):
        x = 20 + i * 160
        b.append(rect(x, lg - 17, 22, 22, col, TINT[col], rx=2, sw=1.4))
        b.append(text(x + 30, lg, label, 19))
    b.append(text(20, lg + 40, "Standard opcodes: B and Zk in OP (0110011) and OP-IMM (0010011); A in AMO (0101111), funct3 010.",
                  19))
    b.append(text(20, lg + 72, "From rtl/core/decoder.v and the extension documents; not a measurement.", 19, fill=MUT))
    return svg(lg + 90, b, "BRV32P instruction formats and custom opcode map")


# ─────────────────────────────────────────────────────────────────────────────
# Figure 5: the mod-q unit
# ─────────────────────────────────────────────────────────────────────────────
def fig_mq():
    b = []
    # stage bands
    b.append(rect(15, 50, 345, 660, BLUE, TINT[BLUE], rx=8, sw=1.2))
    b.append(text(187, 38, "EX", 22, "middle", "bold"))
    b.append(rect(395, 50, 590, 660, GREEN, TINT[GREEN], rx=8, sw=1.2))
    b.append(text(690, 38, "MEM", 22, "middle", "bold"))
    b.append(rect(366, 50, 22, 660, INK, "#d9d9d4", rx=2, sw=1.4))
    b.append(text(377, 734, "EX/MEM", 19, "middle", "bold"))
    # EX
    b += box(30, 70, 315, 80, ["rs1, rs2 (forwarded); zero", "unless an mq op is in EX"], BLUE)
    b += box(30, 175, 150, 80, ["x = ζ or", "the rs1 lane"], BLUE)
    b += box(30, 280, 150, 80, ["p = x · b", "16 × 16"], BLUE)
    b += box(195, 280, 150, 80, ["m = ζq′ · b", "mod 2¹⁶"], BLUE)
    b += box(30, 385, 315, 80, ["gsmul2: d = b − a mod q", "(kept in m)"], BLUE)
    b += box(30, 560, 315, 125, ["state: q, q′, ζ, ζq′", "set by mq.cfg, mq.zeta", "at the EX-to-MEM edge;", "reset q 3329, q′ 3327"],
             VERM, VERM)
    b.append(arrow(105, 150, 105, 175))
    b.append(arrow(105, 255, 105, 280))
    b.append(arrow(270, 150, 270, 280))
    b.append(path([(105, 360), (105, 372), (366, 372)], INK))
    b.append(path([(270, 360), (270, 372)], INK, head=False))
    b.append(path([(187, 465), (187, 480), (366, 480)], INK))
    # registers
        # MEM first cycle
    b += box(410, 65, 565, 130, ["First MEM cycle, mqmul2 and gsmul2 (a stall)",
                                 "mqmul2: m = p[15:0] · q′ mod 2¹⁶",
                                 "gsmul2: p = ζ · d, m = ζq′ · d mod 2¹⁶",
                                 "then p and m are loaded again"], ORANGE, ORANGE, bold_first=True, gap=28)
    b.append(arrow(388, 110, 410, 110, INK))
    b.append(arrow(410, 160, 388, 160, ORANGE))
    # a, b (rs1, rs2 registered at the end of EX) for the add, subtract and finish
    b.append(path([(388, 222), (880, 222), (880, 245)], INK))
    b.append(path([(780, 222), (780, 417), (770, 417)], INK))
    b.append(text(395, 215, "a, b", 19, weight="bold"))
    # MEM final
    b += box(410, 245, 360, 80, ["s = p + m · q (16 × 16 multiply,", "33-bit add); t = s >> 16"], GREEN)
    b.append(arrow(388, 285, 410, 285, INK))
    b += box(410, 355, 360, 125, ["mq_finish, per lane: every", "result a + t − kq, a − t + kq,",
                                  "t − kq (k = 0, 1, 2) at once;", "two selects pick one"], GREEN)
    b.append(arrow(590, 325, 590, 355))
    b += box(795, 245, 180, 125, ["mqadd2, mqsub2:", "addq, subq;", "mq.rd, mq.rdz:", "the state"], GREEN)
    b += box(480, 560, 300, 60, ["result_mem"], GREEN)
    b.append(arrow(590, 480, 590, 560))
    b.append(path([(885, 370), (885, 590), (780, 590)], INK))
    b.append(path([(630, 620), (630, 680), (690, 680)], INK))
    b.append(text(700, 687, "MEM result, MEM/WB", 19))
    # notes
    notes = ["Latency: one MEM cycle for ctadd2, ctsub2, mqadd2, mqsub2; two (one stall) for mqmul2 and gsmul2.",
             "A dependent instruction waits one cycle (mul-use), as after a multiply.",
             "Worst routed ASIC path on both kits: the m · q multiply-add and mq_finish into mem_result_wb",
             "(tool estimate, doc/fmax_study.md). Structure from rtl/core/mq_unit.v and mq_finish.v."]
    for i, s in enumerate(notes):
        b.append(text(20, 775 + i * 28, s, 19, fill=INK if i < 2 else MUT))
    return svg(775 + 4 * 28, b, "mq_unit datapath")


# ─────────────────────────────────────────────────────────────────────────────
# Figure 6: the caches
# ─────────────────────────────────────────────────────────────────────────────
def fig_cache():
    b = []
    x0, x1 = 60, 940
    pb = (x1 - x0) / 32

    def bx(bit):
        return x0 + (31 - bit) * pb

    b.append(text(20, 30, "Address split, both caches (64 sets, 2 ways, 16-byte lines: 2 KB each)", 21, weight="bold"))
    for hi, lo, name, col in [(31, 10, "tag [31:10], 22 bits", BLUE), (9, 4, "set [9:4]", ORANGE),
                              (3, 2, "word", GREEN), (1, 0, "byte", GREY)]:
        x, w = bx(hi), (hi - lo + 1) * pb
        b.append(rect(round(x, 1), 60, round(w, 1), 50, col, TINT[col], rx=0, sw=1.4))
        b.append(text(round(x + w / 2, 1), 92, name, 19, "middle"))
        b.append(text(round(x + 3, 1), 54, str(hi), 19, fill=MUT))
    # I-cache panel
    b.append(rect(15, 140, 475, 600, SKY, TINT[SKY], rx=8, sw=1.2))
    b.append(text(30, 170, "icache (fetch, read only)", 21, weight="bold"))
    b += box(30, 190, 445, 55, ["IF1: addr_next gives set and word"], SKY)
    for i, s in enumerate(["tag0", "tag1", "data0", "data1"]):
        b += box(30 + i * 113, 275, 105, 55, [s], SKY)
    b.append(text(252, 357, "block RAM, registered read port", 19, "middle"))
    b += box(30, 375, 445, 80, ["IF2: compare both tags with the", "registered address; valid, LRU in flops"], SKY)
    b += box(30, 485, 445, 55, ["way select: rdata, ready (hit: 1 cycle)"], SKY)
    b += box(30, 570, 445, 150, ["miss: S_IDLE → S_FILL (4 words on", "AXI M0) → S_DONE (delivers the word",
                                  "asked for) → S_IDLE. FENCE.I clears", "every valid bit."], SKY, align="start")
    b.append(arrow(252, 245, 252, 275))
    b.append(arrow(455, 330, 455, 375))
    b.append(arrow(252, 455, 252, 485))
    # D-cache panel
    b.append(rect(510, 140, 475, 600, GREEN, TINT[GREEN], rx=8, sw=1.2))
    b.append(text(525, 170, "dcache (MEM stage)", 21, weight="bold"))
    b += box(525, 190, 445, 55, ["MEM: addr, rd, wr, width, wdata"], GREEN)
    b += box(525, 270, 445, 55, ["addr[31:28] = 2: bypass, one bus access"], ORANGE, ORANGE)
    b += box(525, 350, 215, 80, ["way 0: tags,", "4-word lines"], GREEN)
    b += box(755, 350, 215, 80, ["way 1: tags,", "4-word lines"], GREEN)
    b.append(text(747, 455, "LUT RAM, combinational hit; valid, LRU in flops", 19, "middle"))
    b += box(525, 470, 445, 80, ["write-through, write-allocate; a store", "hit writes the line and the buffer"], GREEN)
    b += box(525, 570, 445, 55, ["write buffer: 1 entry; drains to AXI M1"], GREEN)
    b += box(525, 645, 445, 80, ["states: IDLE, FILL (4 words), FILL_DONE,", "UNC_RD, UNC_DONE, WRITE_THROUGH"], GREEN,
             align="start")
    b.append(arrow(747, 245, 747, 270))
    b.append(arrow(747, 325, 747, 350))
    b.append(arrow(747, 550, 747, 570))
    b.append(text(20, 775, "Miss penalty, measured in simulation: 13 cycles for a clean I-cache miss; mean 13.0 (data side) and",
                  19, fill=MUT))
    b.append(text(20, 802, "14.1 to 14.6 (instruction side) over the benchmarks (doc/cache_sweeps.md).", 19, fill=MUT))
    b.append(text(20, 829, "Structure from rtl/cache/icache.v and rtl/cache/dcache.v.", 19, fill=MUT))
    return svg(845, b, "BRV32P cache organisation")


def main():
    figs = {"ds_soc.svg": fig_soc, "ds_pipeline.svg": fig_pipeline, "ds_memmap.svg": fig_memmap,
            "ds_encoding.svg": fig_encoding, "ds_mq.svg": fig_mq, "ds_cache.svg": fig_cache}
    for name, fn in figs.items():
        WARN.clear()
        with open(os.path.join(HERE, name), "w", encoding="utf-8") as f:
            f.write(fn())
        print(f"wrote {name}" + "".join(f"\n  {w}" for w in WARN))


if __name__ == "__main__":
    main()
