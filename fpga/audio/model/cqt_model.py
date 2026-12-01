"""Constant-Q transform for the STFT demo: Brown-Puckette's sparse spectral kernel on a 512-point FFT, with octave
decimation so that the same kernel serves every octave. Integer model of board/sw/cqt.h (bit exact), and a float
reference (the same kernel computed directly in the time domain on floating-point decimated signals) to judge it by.

  12 bins per octave, 5 octaves from A2 (110 Hz): 60 bins, 110 Hz .. 3322 Hz (top bin G#7 is 3322 Hz).
  Q = 1 / (2^(1/12) - 1) = 16.82. Octave 0 is the top one (1760..3520 Hz, full rate), octave o runs at fs / 2^o.
  A CQT frame takes 512 new input samples (hop 512, 76.3 frames per second). Each octave keeps its latest 512 samples.
  A kernel's temporal window is a Hann window of N_k = Q fs_o / f_k samples (<= 377), at the end of the 512-sample
  buffer; its FFT is kept where it exceeds KTHR of its peak (the 'sparse' kernel); the coefficients are Q15.
"""
import math
import numpy as np
import stft_model as S

FS = S.FS
B, NOCT, FMIN, NFFT = 12, 5, 110.0, 512
FTOP = FMIN * 2 ** (NOCT - 1)             # 1760 Hz: the lowest bin of the top octave
Q = 1.0 / (2 ** (1.0 / B) - 1)
KTHR = 0.0054                              # Brown & Puckette's threshold, relative to the kernel's largest coefficient
HOP = 512
NBINS = B * NOCT
DEC_TAPS = 11
DEC_FC = 0.20                              # cut-off, as a fraction of the input rate


def dec_filter():
    n = np.arange(DEC_TAPS) - (DEC_TAPS - 1) / 2
    h = np.sinc(2 * DEC_FC * n) * np.hamming(DEC_TAPS)
    h = h / h.sum()
    q = [int(round(v * 32768)) for v in h]
    q[DEC_TAPS // 2] += 32768 - sum(q)      # the taps sum to exactly 1.0 (DC gain 1)
    return q


def kernels():
    """For each bin of the top octave (k = 0..11): (list of (j, kr, ki) Q15 entries, N_k). Frequencies relative to the octave's rate."""
    out = []
    for k in range(B):
        nu = FTOP * 2 ** (k / B) / FS            # cycles per sample, octave 0
        nk = int(round(Q / nu))
        assert nk <= NFFT, nk
        m = np.arange(NFFT)
        w = np.zeros(NFFT)
        w[NFFT - nk:] = np.hanning(nk + 2)[1:-1]
        w = w / w.sum() * 0.5                    # sum |k| = 1/2: a tone of amplitude A gives |c| = A/4, the STFT's scale
        kt = w * np.exp(2j * np.pi * nu * m)
        K = np.fft.fft(kt)
        pos = np.arange(NFFT // 2 + 1)
        keep = [j for j in pos if abs(K[j]) > KTHR * np.abs(K[pos]).max()]
        ent = []
        for j in keep:
            kr = int(round(K[j].real * 2 * 32768)); ki = int(round(K[j].imag * 2 * 32768))
            ent.append((j, max(-32767, min(32767, kr)), max(-32767, min(32767, ki))))
        out.append((ent, nk))
    return out


KERN = kernels()
H = dec_filter()


def sat16(v):
    return S.sat16(v)


def decimate(stream):
    """stream: hist(10) + new samples (new length even). Returns len(new)//2 outputs, Q15 FIR, rounded and saturated."""
    n = (len(stream) - (DEC_TAPS - 1)) // 2
    return [sat16((sum(H[k] * stream[2 * j + k] for k in range(DEC_TAPS)) + 0x4000) >> 15) for j in range(n)]


def fft_real512(x):
    """512 real samples (int16) -> X (list of (re, im)), the firmware's fixed-point FFT (no window), bins 0..255."""
    brev = S.bitrev_table()
    y = [(x[brev[i]], 0) for i in range(NFFT)]
    y = S.fft_q15(y)
    return y[:NFFT // 2 + 1]


def cq_octave(X):
    """The 12 complex coefficients of one octave from X (as the firmware: int32 sums, >> 16)."""
    res = []
    for ent, nk in KERN:
        ar = ai = 0
        for j, kr, ki in ent:
            xr, xi = X[j]
            ar += xr * kr + xi * ki
            ai += xi * kr - xr * ki
        res.append((sat16((ar + 0x8000) >> 16), sat16((ai + 0x8000) >> 16)))
    return res


class CQT:
    """Stateful integer model: feed 512 raw samples per frame (after the gain), get 60 display bytes (bin 0 = 110 Hz)."""

    def __init__(self):
        self.buf = [[0] * NFFT for _ in range(NOCT)]       # per octave (0 = top), the latest 512 samples
        self.hist = [[0] * (DEC_TAPS - 1) for _ in range(NOCT)]

    def frame(self, new):
        assert len(new) == HOP
        stream = list(new)
        for o in range(NOCT):
            self.buf[o] = (self.buf[o] + stream)[-NFFT:]
            if o < NOCT - 1:
                s = self.hist[o + 1] + stream
                self.hist[o + 1] = s[-(DEC_TAPS - 1):]
                stream = decimate(s)
        mags, L, d = [0] * NBINS, [0] * NBINS, [0] * NBINS
        for o in range(NOCT):
            X = fft_real512(self.buf[o])
            for k, (re, im) in enumerate(cq_octave(X)):
                b = (NOCT - 1 - o) * B + k
                mags[b] = S.magnitude(re, im)
                L[b] = S.level(mags[b])
                d[b] = S.display_byte(L[b])
        return dict(d=d, L=L, mags=mags)


def display_row(d):
    """60 CQT bytes -> 120 display entries: bin b at entry 2b, the in-between entries the mean of the neighbours."""
    out = []
    for b in range(NBINS):
        out.append(d[b])
        out.append((d[b] + d[b + 1] + 1) >> 1 if b + 1 < NBINS else d[b])
    return out


HZ = [round(FMIN * 2 ** (b / B)) for b in range(NBINS + 1)]       # bin centres, to the nearest hertz


def peak(L, mags):
    """Peak bin (the first of equal magnitudes) and its frequency: the bin centre moved by a parabola through the levels
    (in 1/128 of the way to the neighbouring centre). Returns (bin, Hz)."""
    k = 0
    for i in range(1, NBINS):
        if mags[i] > mags[k]: k = i
    a, b, c = L[k - 1] if k > 0 else L[k], L[k], L[k + 1] if k + 1 < NBINS else L[k]
    den = a - 2 * b + c
    d = 0 if den == 0 else max(-128, min(128, S.tdiv(128 * (a - c), den)))
    nb = k + 1 if d > 0 else k - 1
    nb = max(0, min(NBINS, nb))
    return k, HZ[k] + S.tdiv(abs(d) * (HZ[nb] - HZ[k]), 128) if d != 0 else HZ[k]


# ---- the float reference: the same kernel as a direct time-domain sum on float decimated signals ----
def reference(signal, nframes=None):
    """signal: float samples. Returns a list of frames of 60 magnitudes (|c|, in the STFT's amplitude scale, i.e. A/4 for a
    full-scale tone), computed without the FFT, the sparse kernel or fixed point: decimate with the ideal filter
    (scipy-free: the same 11-tap filter in float), take the last 512 samples of each octave, and sum x[m] conj(k[m])."""
    h = np.array(H, float) / 32768
    out = []
    n = len(signal) // HOP
    sigs = [np.asarray(signal, float)]
    for o in range(1, NOCT):
        s = np.convolve(sigs[-1], h, "full")[:len(sigs[-1])]       # causal FIR (the group delay of 5 samples is ignored by the comparison)
        sigs.append(s[::2])
    for fr in range(nframes or n):
        mags = [0.0] * NBINS
        end = (fr + 1) * HOP
        for o in range(NOCT):
            e = end // (2 ** o)
            x = sigs[o][e - NFFT:e] if e >= NFFT else np.concatenate([np.zeros(NFFT - e), sigs[o][:e]])
            for k in range(B):
                nu = FTOP * 2 ** (k / B) / FS
                nk = int(round(Q / nu))
                w = np.zeros(NFFT)
                w[NFFT - nk:] = np.hanning(nk + 2)[1:-1]
                w = w / w.sum() * 0.5
                m = np.arange(NFFT)
                c = np.sum(x * np.conj(w * np.exp(2j * np.pi * nu * m)))
                mags[(NOCT - 1 - o) * B + k] = abs(c)
        out.append(mags)
    return out
