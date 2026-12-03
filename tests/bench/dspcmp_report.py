#!/usr/bin/env python3
"""The report of the DSP comparison (run_dspcmp.sh; doc/dsp_vs_standard.md).

Usage: dspcmp_report.py <build dir>      (PLOT=<dir>: also write dsp_vs_standard.svg there)

Reads, from <build dir>: rtl.marks (the RTL's cycle at each BENCH_MARK),
dspcmp.spike and dspcmp.dis (the RTL program on Spike), dspcmp_f.spike and
dspcmp_f.dis (the F build on Spike), the two ELFs. Prints markdown and writes
report.json.

1. Measured: the cycles of each warm window on the RTL (marker m to m+1).
2. The timing model (dspcmp_model.py) run on the RTL program's Spike log; its
   one free parameter, the write-buffer drain time, is the value in 1..6 with
   the smallest total error over the windows with no Xbrvdsp and no FP (the
   plain fixed point and the soft float); the per-window error is printed.
3. Estimated: the model on the F build, FP latency 2, 3 and 4.
4. Accuracy (gen_dspcmp.py snr) and .text bytes per kernel (nm -S).
"""
import json
import math
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import dspcmp_model as model  # noqa: E402

CROSS = os.environ.get("CROSS", "riscv64-unknown-elf-")

# kernel: (work units, unit name, {version: (markers, functions)})
KERNELS = {
    "fir": (64 * 16, "tap", "16-tap FIR, 64 outputs", {
        "rv32im": ([200], ["fir_q15"]),
        "xbrvdsp": ([210], ["fir_q15_lp"]),
        "soft": ([220], ["fir_f32"]),
        "f": ([220], ["fir_f32"])}),
    "energy": (256, "sample", "sum of squares (a dot product), 256 samples", {
        "rv32im": ([202], ["energy_q15"]),
        "xbrvdsp": ([212], ["energy_q15_lp"]),
        "soft": ([222], ["energy_f32"]),
        "f": ([222], ["energy_f32"])}),
    "biquad": (2 * 256, "sample per section", "two-section biquad IIR, 256 samples", {
        "rv32im": ([204], ["biquad_q14"]),
        "xbrvdsp": ([214], ["biquad_q14_mac"]),
        "soft": ([224], ["biquad_f32"]),
        "f": ([224], ["biquad_f32"])}),
    "fft": (6 * 32, "butterfly", "64-point complex FFT (bit-reversed copy + 6 radix-2 stages)", {
        "rv32im": ([206, 208], ["fft_bitrev", "fft_stages"]),
        "xbrvdsp": ([216, 218], ["fft_bitrev_agu", "fft_stages_packed"]),
        "soft": ([226, 228], ["fft_bitrev_f32", "fft_stages_f32"]),
        "f": ([226, 228], ["fft_bitrev_f32", "fft_stages_f32"])}),
}
CONTEXT = {"fir_mac (the MAC alone)": (230, 64 * 16, "tap"), "energy_mac (the MAC alone)": (232, 256, "sample")}
NAMES = {"rv32im": "RV32IM fixed point (plain C)", "xbrvdsp": "Xbrvdsp fixed point",
         "soft": "float32, soft float (libgcc)", "f": "float32 on RV32IMF"}
CALIB = [200, 202, 204, 206, 208, 220, 222, 224, 226, 228]
WINDOW = {200: "fir, RV32IM fixed point", 202: "energy, RV32IM fixed point", 204: "biquad, RV32IM fixed point",
          206: "fft bit-reversed copy, RV32IM", 208: "fft stages, RV32IM fixed point",
          220: "fir, soft float", 222: "energy, soft float", 224: "biquad, soft float",
          226: "fft bit-reversed copy, float32", 228: "fft stages, soft float"}
LATS = (2, 3, 4)
SOFTFLOAT = ["__addsf3", "__subsf3", "__mulsf3", "__clzsi2"]


def rtl_marks(path):
    at = {}
    for line in open(path):
        n, c = line.split()
        at.setdefault(int(n), int(c))       # the first time each marker retires: they are unique here
    return {m: at[m + 1] - at[m] for m in at if m % 2 == 0 and m + 1 in at}


def sizes(elf):
    out = subprocess.run([CROSS + "nm", "-S", elf], capture_output=True, text=True, check=True).stdout
    s = {}
    for line in out.split("\n"):
        p = line.split()
        if len(p) == 4 and p[2] in "tT":
            s[p[3]] = int(p[1], 16)
    return s


def main():
    b = sys.argv[1]
    rtl = rtl_marks(os.path.join(b, "rtl.marks"))
    fits = {}
    for w in range(1, 7):
        r = model.run(os.path.join(b, "dspcmp.spike"), os.path.join(b, "dspcmp.dis"), (3,), wbuf=w)
        fits[w] = (sum(abs(r[m]["cycles"][3] - rtl[m]) for m in CALIB), r)
    wbuf = min(fits, key=lambda w: fits[w][0])
    calib = fits[wbuf][1]
    est = model.run(os.path.join(b, "dspcmp_f.spike"), os.path.join(b, "dspcmp_f.dis"), LATS, wbuf=wbuf)
    snr = json.loads(subprocess.run([sys.executable, os.path.join(HERE, "gen_dspcmp.py"), "snr",
                                     os.path.join(b, "dspcmp_f.spike"), os.path.join(b, "dspcmp_f.elf")],
                                    capture_output=True, text=True, check=True).stdout.replace("Infinity", "1e999"))
    sz = sizes(os.path.join(b, "dspcmp.elf"))
    szf = sizes(os.path.join(b, "dspcmp_f.elf"))

    out = []
    pr = out.append
    pr("## Model check against the RTL (windows with no Xbrvdsp and no FP)\n")
    pr(f"Write-buffer drain fitted: {wbuf} cycles (total absolute error over the windows, by drain time: "
       + ", ".join(f"{w}: {fits[w][0]:,}" for w in fits) + ").\n")
    pr("| window | instructions | RTL cycles (measured) | model cycles | error |")
    pr("|---|--:|--:|--:|--:|")
    errs = []
    for m in CALIB:
        mc, rc = calib[m]["cycles"][3], rtl[m]
        errs.append((mc - rc) / rc)
        pr(f"| {WINDOW[m]} | {calib[m]['instrs']:,} | {rc:,} | {mc:,} | {100 * (mc - rc) / rc:+.1f}% |")
    worst = max(abs(e) for e in errs)
    pr(f"\nLargest error {100 * worst:.1f}%.\n")

    res = {"wbuf": wbuf, "model_worst_error": worst, "kernels": {}}
    pr("## Per kernel\n")
    for k, (units, unit, what, vers) in KERNELS.items():
        pr(f"### {k}: {what}\n")
        pr(f"| version | cycles | basis | per {unit} | speed-up vs RV32IM | SNR (dB) | .text (bytes) |")
        pr("|---|--:|---|--:|--:|--:|--:|")
        base = sum(rtl[m] for m in vers["rv32im"][0])
        kr = res["kernels"][k] = {"units": units, "unit": unit}
        for v, (marks, fns) in vers.items():
            if v == "f":
                cyc = {L: sum(est[m]["cycles"][L] for m in marks) for L in LATS}
                c = cyc[3]
                basis = f"estimated (model; FP latency 2-4: {cyc[2]:,}-{cyc[4]:,})"
                text = sum(szf.get(f, 0) for f in fns)
                instrs = sum(est[m]["instrs"] for m in marks)
                mix = {}
                for m in marks:
                    for cl, n in est[m]["mix"].items():
                        mix[cl] = mix.get(cl, 0) + n
            else:
                c = sum(rtl[m] for m in marks)
                cyc = {}
                basis = "measured (RTL)"
                text = sum(sz.get(f, 0) for f in fns)
                instrs = sum(calib[m]["instrs"] for m in marks) if v != "xbrvdsp" else None
                mix = None
            s = snr[k]["fixed" if v in ("rv32im", "xbrvdsp") else ("soft" if v == "soft" else "hard")]
            stxt = "exact" if s is None or s > 900 else f"{s:.1f}"
            rng = ""
            if v == "f":
                rng = f" ({base / cyc[4]:.2f}-{base / cyc[2]:.2f})"
            pr(f"| {NAMES[v]} | {c:,} | {basis} | {c / units:.2f} | {base / c:.2f}x{rng} | {stxt} | {text:,} |")
            kr[v] = {"cycles": c, "cycles_by_latency": cyc, "basis": basis.split(" (")[0], "per_unit": c / units,
                     "speedup": base / c, "snr_db": None if stxt == "exact" else s, "text": text,
                     "instrs": instrs, "mix": mix}
        pr("")
    lib = sum(sz.get(f, 0) for f in SOFTFLOAT)
    pr(f"Soft float also links libgcc's {', '.join(SOFTFLOAT)}: {lib:,} bytes of .text, shared by all four kernels.\n")
    res["softfloat_lib_text"] = lib
    res["hard_differs"] = snr.get("hard_differs")
    pr("## For context: the MAC alone (measured, RTL)\n")
    pr("| kernel | cycles | per unit |")
    pr("|---|--:|--:|")
    for name, (m, units, unit) in CONTEXT.items():
        pr(f"| {name} | {rtl[m]:,} | {rtl[m] / units:.2f} per {unit} |")
        res[name] = rtl[m]
    pr("")
    pr("## F build: instruction mix in the timed windows (Spike)\n")
    pr("| kernel | instructions | fp-arith | fp-other | fp-load | fp-store | integer |")
    pr("|---|--:|--:|--:|--:|--:|--:|")
    for k in KERNELS:
        f = res["kernels"][k]["f"]
        mx = f["mix"]
        fp = sum(mx.get(c, 0) for c in ("fp-arith", "fp-other", "fp-load", "fp-store"))
        pr(f"| {k} | {f['instrs']:,} | {mx.get('fp-arith', 0):,} | {mx.get('fp-other', 0):,} | "
           f"{mx.get('fp-load', 0):,} | {mx.get('fp-store', 0):,} | {f['instrs'] - fp:,} |")
    if snr.get("hard_differs"):
        pr("\nF-build outputs that differ in any bit from the soft-float ones (fmadd rounds once): "
           + ", ".join(f"{k} {v}" for k, v in snr["hard_differs"].items()) + ".")
    print("\n".join(out))
    with open(os.path.join(b, "report.json"), "w") as f:
        json.dump(res, f, indent=1, default=str)

    plots = os.environ.get("PLOT")
    if plots:
        plot(res, plots)


def plot(res, d):
    import matplotlib
    matplotlib.use("svg")
    import matplotlib.pyplot as plt
    matplotlib.rcParams["svg.hashsalt"] = "dspcmp"
    os.makedirs(d, exist_ok=True)
    ks = list(KERNELS)
    vs = ["rv32im", "xbrvdsp", "soft", "f"]
    colours = {"rv32im": "#9a9a9a", "xbrvdsp": "#4d4d4d", "soft": "#d9d9d9", "f": "#ffffff"}
    fig, ax = plt.subplots(figsize=(11, 3.6))
    width = 0.2
    for i, v in enumerate(vs):
        xs = [j + (i - 1.5) * width for j in range(len(ks))]
        ys = [res["kernels"][k][v]["per_unit"] for k in ks]
        kw = {"color": colours[v], "edgecolor": "#4d4d4d"}
        if v == "f":
            lo = [ys[j] - res["kernels"][k]["f"]["cycles_by_latency"][2] / res["kernels"][k]["units"] for j, k in enumerate(ks)]
            hi = [res["kernels"][k]["f"]["cycles_by_latency"][4] / res["kernels"][k]["units"] - ys[j] for j, k in enumerate(ks)]
            kw.update(hatch="///", yerr=[lo, hi], capsize=3, error_kw={"ecolor": "#4d4d4d", "lw": 1})
        label = NAMES[v] + (" (estimate, FP latency 2-4)" if v == "f" else " (RTL)")
        ax.bar(xs, ys, width, label=label, **kw)
        tops = [y + hi[j] for j, y in enumerate(ys)] if v == "f" else ys
        for x, y, top in zip(xs, ys, tops):
            ax.text(x, top * 1.08, f"{y:.1f}", ha="center", va="bottom", fontsize=7)
    ax.set_yscale("log")
    ax.set_xticks(range(len(ks)))
    ax.set_xticklabels([f"{k}\n(cycles per {res['kernels'][k]['unit']})" for k in ks], fontsize=8)
    ax.set_ylabel("cycles per unit (log scale)")
    ax.set_ylim(0.5, 3000)
    ax.legend(fontsize=8, ncol=2, loc="upper left")
    ax.set_title("Cycles per unit of work, warm caches: Xbrvdsp against RV32IM, soft float and an RV32IMF estimate",
                 fontsize=10)
    fig.tight_layout()
    fig.savefig(os.path.join(d, "dsp_vs_standard.svg"), metadata={"Date": None})
    plt.close(fig)


if __name__ == "__main__":
    main()
