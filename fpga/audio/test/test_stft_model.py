#!/usr/bin/env python3
"""Accuracy of the integer STFT and CQT models against numpy references (requirements R7 and R14); prints the figures
that doc/stft_demo.md quotes. No simulator: run with python3 (or pytest)."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
import numpy as np
import stft_model as M
import cqt_model as C

FS = M.FS


def stft_accuracy():
    sig = M.test_signals()
    out = {}
    for name, x in sig.items():
        worst, nb, pk_err, w32 = 0.0, 0, None, 0.0
        for off in range(0, len(x) - 512 + 1, 128):
            f = M.frame(x[off:off + 512]); ref = M.numpy_reference(x[off:off + 512])
            m = np.array(f["mags"], float)
            sel = ref >= 16
            sel32 = ref >= 32
            if sel.any():
                e = np.abs(20 * np.log10(np.maximum(m[sel], 1e-9) / ref[sel]))
                worst = max(worst, float(e.max())); nb += int(sel.sum())
            if sel32.any():
                w32 = max(w32, float(np.abs(20 * np.log10(np.maximum(m[sel32], 1e-9) / ref[sel32])).max()))
            if name.startswith("tone"):
                f0 = 1000.0 if name == "tone_1k" else 3250.0
                pk_err = abs(f["peak_hz"] - f0)
        out[name] = dict(worst_db=round(worst, 2), worst_db_ge32=round(w32, 2), bins_compared=nb, peak_err_hz=pk_err)
    return out


def stft_tone_sweep():
    """Peak-frequency error over a sweep of tone frequencies (parabolic interpolation on the levels)."""
    worst = 0.0
    for f0 in np.arange(300.0, 9000.0, 137.0):
        t = np.arange(512) / FS
        x = [int(round(0.5 * 32767 * np.sin(2 * np.pi * f0 * t[i] + 0.4))) for i in range(512)]
        worst = max(worst, abs(M.frame(x)["peak_hz"] - f0))
    return round(worst, 2)


def cqt_accuracy():
    res = {}
    cases = {"A2": [110.0], "A3": [220.0], "A4": [440.0], "C5": [523.25], "1 kHz": [1000.0], "3 kHz": [3000.0],
             "chord C3 E4 1.5k": [130.81, 329.63, 1500.0]}
    nfr = 12
    for name, fl in cases.items():
        t = np.arange(C.HOP * nfr) / FS
        x = sum(0.5 / len(fl) * np.sin(2 * np.pi * f * t + 0.3 * i) for i, f in enumerate(fl)) * 32767
        xi = [int(round(v)) for v in x]
        c = C.CQT()
        fr = [c.frame(xi[i * C.HOP:(i + 1) * C.HOP]) for i in range(nfr)]
        ref = np.array(C.reference(x, nfr)[-1]); m = np.array(fr[-1]["mags"], float)
        sel = ref >= ref.max() / 100.0            # within 40 dB of the peak
        err = np.abs(20 * np.log10(np.maximum(m[sel], 1e-9) / ref[sel]))
        pb, hz = C.peak(fr[-1]["L"], fr[-1]["mags"])
        want = max(fl, key=lambda f: 1)            # first (strongest or equal) component
        near = min(fl, key=lambda f: abs(np.log2(hz / f)))
        res[name] = dict(worst_db=round(float(err.max()), 2), bins=int(sel.sum()), peak_hz=hz,
                         nearest_component_hz=near, freq_err_percent=round(100 * abs(hz - near) / near, 2))
    return res


def test_all():
    s = stft_accuracy()
    for k, v in s.items():
        assert v["worst_db"] <= 1.5 and v["worst_db_ge32"] <= 0.75, (k, v)
        if v["peak_err_hz"] is not None: assert v["peak_err_hz"] <= 5.0, (k, v)
    assert stft_tone_sweep() <= 5.0
    c = cqt_accuracy()
    for k, v in c.items():
        assert v["worst_db"] <= 1.5, (k, v)
        assert v["freq_err_percent"] <= 2.0, (k, v)


if __name__ == "__main__":
    print("STFT, level error against numpy, bins >= 16 counts:")
    for k, v in stft_accuracy().items(): print(" ", k, v)
    print("STFT, worst peak-frequency error over tones 300..9000 Hz (Hz):", stft_tone_sweep())
    print("CQT, against the float reference, bins within 40 dB of the peak:")
    for k, v in cqt_accuracy().items(): print(" ", k, v)
    test_all(); print("MODEL ACCURACY PASS")
