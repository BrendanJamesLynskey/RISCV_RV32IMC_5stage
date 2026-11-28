"""Python model of rtl/cic_decim.v (and the PDM encoder used to test it).

cic_decimate(bits): 4th-order CIC, decimation R = 64, 25-bit modular
arithmetic, then sat16(y >> 9). Bit-exact with the RTL.
sigma_delta(x): a 2nd-order sigma-delta modulator, a stand-in for the mic.
"""
import math

R, N, W = 64, 4, 25


def wrap(v, w=W):
    v &= (1 << w) - 1
    return v - (1 << w) if v >> (w - 1) else v


def cic_decimate(bits, r=R, n=N, w=W):
    """bits: iterable of 0/1 (the sampled PDM stream). Returns the 16-bit samples."""
    integ = [0] * n
    comb = [0] * n
    out = []
    for k, b in enumerate(bits):
        v = 1 if b else -1
        for s in range(n):
            integ[s] = wrap(integ[s] + v, w)
            v = integ[s]
        if k % r == r - 1:
            y = v
            for s in range(n):
                d = wrap(y - comb[s], w)
                comb[s] = y
                y = d
            out.append(max(-32768, min(32767, y >> (w - 16))))
    return out


def sigma_delta(x):
    """x: floats in [-1, 1]. Returns a list of 0/1 bits (2nd-order, 1-bit)."""
    i1 = i2 = 0.0
    y = 1.0
    bits = []
    for v in x:
        i1 += v - y
        i2 += i1 - y
        y = 1.0 if i2 >= 0 else -1.0
        bits.append(1 if y > 0 else 0)
    return bits


def tone_bits(freq=1000.0, amp=0.5, n_bits=64 * 320, fs=2.5e6):
    return sigma_delta([amp * math.sin(2 * math.pi * freq * k / fs) for k in range(n_bits)])
