"""Bit-exact model of rtl tone_src.v: NCO + quarter-wave ROM + 2nd-order sigma-delta. tone_bits(ftw, n, amp_sh) -> list of 0/1."""
import math

ROM = [round(32767 * math.sin((i + 0.5) * math.pi / 2048)) for i in range(1024)]


def ftw_for(freq, fstrobe=2.5e6):
    return round(freq / fstrobe * 2 ** 32) & 0xFFFFFFFF


def tone_bits(ftw, n, amp_sh=0, phase0=0):
    """ftw may be an int or a function k -> ftw (a chirp: the register changes between strobes)."""
    phase, i1, i2, y = phase0, 0, 0, 32768
    out = []
    for k in range(n):
        f = ftw(k) if callable(ftw) else ftw
        qi = (~(phase >> 20) & 0x3FF) if (phase >> 30) & 1 else (phase >> 20) & 0x3FF
        mag = ROM[qi] >> (1 + amp_sh)
        v = -mag if (phase >> 31) & 1 else mag
        n1 = i1 + v - y
        n2 = i2 + n1 - y
        i1, i2 = n1, n2
        y = 32768 if n2 >= 0 else -32768
        out.append(1 if n2 >= 0 else 0)
        phase = (phase + f) & 0xFFFFFFFF
    return out
