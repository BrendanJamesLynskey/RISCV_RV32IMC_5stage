#!/usr/bin/env python3
"""Say, for each run_ct.sh case, whether the tampered ciphertext decrypts to the
same message m' as the valid one (then Decaps handles equal internal values and
only the compare differs) or to a different one (then the secret-dependent
values inside Decaps differ too, which is what a timing leak would need).

Usage: ct_cases.py name:byte:xor ...      (byte 65535 = a random ciphertext, seed xor)
"""
import sys

import gen_kem
import mlkem

P = gen_kem.P


def tamper(c, pos, xr):
    c = bytearray(c)
    if pos == 0xFFFF:
        g, seed = gen_kem.lcg(xr), None
        c = bytearray((next(g) >> 16) & 0xFF for _ in range(len(c)))
    else:
        c[pos] ^= xr
    return bytes(c)


def main():
    d, z, m = gen_kem.rand_bytes(32, 61), gen_kem.rand_bytes(32, 67), gen_kem.rand_bytes(32, 71)
    ek, dk = mlkem.keygen(d, z, P)
    K, c = mlkem.encaps(ek, m, P)
    dk_pke = dk[:384 * P[0]]
    m0 = mlkem.pke_decrypt(dk_pke, c, P)
    for case in sys.argv[1:]:
        name, pos, xr = case.split(":")
        c2 = tamper(c, int(pos), int(xr, 0))
        m2 = mlkem.pke_decrypt(dk_pke, c2, P)
        bits = bin(int.from_bytes(m0, "little") ^ int.from_bytes(m2, "little")).count("1")
        print(f"{name:<8} first differing byte {next((i for i in range(len(c)) if c[i] != c2[i]), 'none')!s:>5}, "
              f"m' differs from m in {bits} bits")


if __name__ == "__main__":
    main()
