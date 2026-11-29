#!/usr/bin/env python3
"""Writes audio_data.h for audio_fir.c: a synthetic PDM tone (1 kHz + 9 kHz, sigma-delta
encoded) decimated by the bit-exact CIC model, the 32 low-pass taps (Q15, cut-off
4 kHz at 39.0625 kHz), and the expected FIR output, computed the way the C code rounds.

Usage: gen_audio_data.py > audio_data.h
"""
import math
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "model"))
import cic_model  # noqa: E402

TAPS, N = 32, 160
FS = 2.5e6 / 64


def taps():
    fc = 4000.0 / FS
    h = []
    for k in range(TAPS):
        m = k - (TAPS - 1) / 2
        s = 2 * fc if m == 0 else math.sin(2 * math.pi * fc * m) / (math.pi * m)
        h.append(s * (0.54 - 0.46 * math.cos(2 * math.pi * k / (TAPS - 1))))
    g = 32768 * 0.98 / sum(h)
    return [max(-32768, min(32767, round(v * g))) for v in h]


def main():
    nb = 64 * (N + 8)
    x = [0.3 * math.sin(2 * math.pi * 1000 * k / 2.5e6) + 0.3 * math.sin(2 * math.pi * 9000 * k / 2.5e6)
         for k in range(nb)]
    xs = cic_model.cic_decimate(cic_model.sigma_delta(x))[8:8 + N]      # skip the CIC start-up
    h = taps()
    y = []
    for n in range(N):
        acc = 1 << 14
        for k in range(TAPS):
            i = n - TAPS + 1 + k
            acc += h[k] * (xs[i] if i >= 0 else 0)
        y.append(max(-32768, min(32767, acc >> 15)))

    def arr(name, v):
        return f"static const int16_t {name}[{len(v)}] __attribute__((aligned(4))) = {{\n  " + \
            ",\n  ".join(", ".join(str(a) for a in v[i:i + 16]) for i in range(0, len(v), 16)) + "\n};\n"
    print(f"#define AUDIO_TAPS {TAPS}\n#define AUDIO_N {N}\n")
    print(arr("audio_h", h))
    print(arr("audio_x", xs))
    print(arr("audio_expect", y))


if __name__ == "__main__":
    main()
