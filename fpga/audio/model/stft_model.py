"""Integer model of the STFT firmware (board/sw/stft_kernel.h), and the numpy reference it is judged against.

Frame: N = 512 samples (Q15, int16), Hann window, complex radix-2 FFT in Q15 (imaginary part zero), every stage
halves its outputs (so the result is X/N), magnitude by alpha-max-beta-min, level L = 16*log2(m) by a table,
display byte d = clamp((L - 16) * 85 >> 6, 0, 255).  fft_q15 is the algorithm of tests/bench/gen_data.py
(and of dsp.c); everything here is integer and must equal the firmware bit for bit.
"""
import math
import numpy as np

N = 512
HOP = 128
NBINS = 128
FS = 100e6 / 40 / 64            # 39062.5 Hz
GAIN_MAX_SHIFT = 7


def q15(v):
    return max(-32767, min(32767, round(v * 32768)))


def hann_q15(n=N):
    return [min(32767, round(32768 * (0.5 - 0.5 * math.cos(2 * math.pi * i / n)))) for i in range(n)]


def twiddles(n=N):
    return [(q15(math.cos(2 * math.pi * k / n)), q15(-math.sin(2 * math.pi * k / n))) for k in range(n // 2)]


def bitrev_table(n=N):
    bits = n.bit_length() - 1
    return [int(format(i, f"0{bits}b")[::-1], 2) for i in range(n)]


LOGTAB = [round(16 * math.log2(1 + (i + 0.5) / 32)) for i in range(32)]


def sat16(v):
    return 32767 if v > 32767 else -32768 if v < -32768 else v


def apply_gain(s, g):
    return sat16(s << g)


def window_copy(x, win=None, brev=None, windowed=True, bitrev=True):
    """Hann-window x[0:N] (Q15) and place it, bit-reversed, as the FFT's input (real part)."""
    win = win or hann_q15()
    brev = brev or bitrev_table()
    xw = [((x[i] * win[i] + 0x4000) >> 15) if windowed else x[i] for i in range(N)]
    y = [0] * N
    for i in range(N):
        y[i] = (xw[brev[i]], 0) if bitrev else (xw[i], 0)
    return y


def fft_q15(y, tw=None, halve=True):
    """In-place on a bit-reversed list of (re, im); each stage halves. Returns the list."""
    tw = tw or twiddles()
    n = len(y)
    y = list(y)
    length = 2
    while length <= n:
        half, step = length // 2, n // length
        for start in range(0, n, length):
            for j in range(half):
                wr, wi = tw[j * step]
                (ar, ai), (br, bi) = y[start + j], y[start + j + half]
                tr = sat16((br * wr - bi * wi + (1 << 14)) >> 15)
                ti = sat16((br * wi + bi * wr + (1 << 14)) >> 15)
                sh = 1 if halve else 0
                y[start + j] = ((ar + tr) >> sh, (ai + ti) >> sh)
                y[start + j + half] = ((ar - tr) >> sh, (ai - ti) >> sh)
        length <<= 1
    return y


def magnitude(re, im):
    a, b = abs(re), abs(im)
    mx, mn = (a, b) if a > b else (b, a)
    return (mx * 246 + mn * 102 + 128) >> 8


def level(m):
    """16 * log2(m) in 1/16 octave steps (0 for m = 0)."""
    if m <= 0:
        return 0
    e = m.bit_length() - 1
    idx = ((m >> (e - 5)) if e >= 5 else (m << (5 - e))) & 31
    return 16 * e + LOGTAB[idx]


def display_byte(L):
    v = ((L - 16) * 85) >> 6
    return 0 if v < 0 else 255 if v > 255 else v


def tdiv(a, b):
    q = abs(a) // abs(b)
    return q if (a >= 0) == (b >= 0) else -q


def peak_hz(L, mags, lo=2):
    """Peak bin by magnitude among bins lo..NBINS-1; parabolic refinement on the levels. Returns (bin, Hz)."""
    k = lo
    for i in range(lo + 1, NBINS):
        if mags[i] > mags[k]:
            k = i
    a, b, c = L[k - 1], L[k], L[k + 1] if k + 1 < NBINS else L[k]
    den = a - 2 * b + c
    d = 0 if den == 0 else max(-128, min(128, tdiv(128 * (a - c), den)))
    return k, ((k * 256 + d) * 39063) >> 17


def frame(samples, gain=0, **kw):
    """samples: N raw int16. Returns dict(d=[128 bytes], L, mags, peak_bin, peak_hz, y)."""
    x = [apply_gain(s, gain) for s in samples]
    y = fft_q15(window_copy(x, **{k: v for k, v in kw.items() if k in ("windowed", "bitrev")}))
    mags = [magnitude(*y[k]) for k in range(NBINS)]
    L = [level(m) for m in mags]
    d = [display_byte(v) for v in L]
    pk, hz = peak_hz(L, mags)
    return dict(d=d, L=L, mags=mags, peak_bin=pk, peak_hz=hz, y=y)


def numpy_reference(samples, gain=0):
    """Float reference: the same Hann window and 1/N scaling, an exact FFT, true magnitude. Returns |X|/N for bins 0..127."""
    x = np.array([apply_gain(s, gain) for s in samples], dtype=float)
    w = np.array(hann_q15(), dtype=float) / 32768.0
    return np.abs(np.fft.fft(x * w))[:NBINS] / N


def test_signals(amp=0.5, n=N + 3 * HOP):
    """Named synthetic inputs (int16): tones, two tones, a chirp."""
    t = np.arange(n) / FS
    A = amp * 32767
    sig = {
        "tone_1k": A * np.sin(2 * np.pi * 1000.0 * t),
        "tone_3k25": A * np.sin(2 * np.pi * 3250.0 * t + 0.3),
        "two_tone": 0.5 * A * np.sin(2 * np.pi * 700.0 * t) + 0.5 * A * np.sin(2 * np.pi * 4100.0 * t),
        "chirp": A * np.sin(2 * np.pi * (300.0 * t + 0.5 * (8000.0 - 300.0) / (n / FS) * t * t)),
    }
    return {k: [int(round(v)) for v in s] for k, s in sig.items()}
