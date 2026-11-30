#!/usr/bin/env python3
"""test_host.py — checks vsensor_host.py's frame, CRC and decoders against hand-built bytes (no board, no simulator)."""
import struct
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vsensor_host as h

# CRC-16/CCITT-FALSE check value
assert h.crc16(b"123456789") == 0x29B1
f = h.frame(h.T_READ, bytes([0x01]))
assert f[0] == 0xC3 and f[1] == 2 and f[2:4] == b"\x01\x00" and h.crc16(f[1:-2]) == int.from_bytes(f[-2:], "little")
# capture word
w = (5 << 28) | (1 << 26) | (1 << 25) | (1 << 24) | (70 << 16) | (60 << 8) | 64
d = h.decode_word(w)
assert d == dict(near=64, other=60, far=70, step=1, trig=1, sat=1, idx=5), d
# stream payload: n = 2^8, sensor 0 constant 64 (sum 16384, sumsq 16384*64), others different
def sens(c, n):
    return struct.pack("<IIHBB", c * n, (c * c * n) & 0xFFFFFFFF, (c * c * n) >> 32, c, c)
p = struct.pack("<IBBHHI", 7, 8, 0b1000, 21845, 40720, 12345) + sens(64, 256) + sens(60, 256) + sens(70, 256)
assert len(p) == 50
s = h.decode_stream(p)
assert s["seq"] == 7 and s["n"] == 256 and s["wave"] == 1
assert abs(s["near"]["mean"] - 64) < 1e-9 and abs(s["near"]["var"]) < 1e-9 and s["far"]["min"] == 70
assert abs(s["vccint_v"] - 1.0) < 1e-3, s["vccint_v"]     # code 21845 x 3 V / 65536 = 0.99998 V
assert abs(s["temp_c"] - 40.0) < 0.1, s["temp_c"]
print("test_host: ok")
