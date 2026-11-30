#!/usr/bin/env python3
"""Write ML-KEM-512 Decaps test vectors for the masked-Decaps host test (masked_host_test.c).

    gen_masked_vectors.py [ACVP_DIR] > vectors.bin

Each record is dk (1632 bytes) || c (768) || K (32): the key Decaps must give. With ACVP_DIR (the folder
holding NIST's ML-KEM-encapDecap-FIPS203.json, the internalProjection.json of github.com/usnistgov/ACVP-Server
gen-val) every ML-KEM-512 decapsulation test goes in, valid or not (the vectors include ciphertexts that
must be rejected). Always added: fresh KeyGen/Encaps cases from the model, a valid ciphertext, a tampered
one and a random one for each of several keys, so the host test also runs without the download.
"""
import hashlib
import json
import os
import sys
import mlkem

P = mlkem.PARAMS[512]


def stream(seed):
    x = hashlib.shake_128(seed).digest(1 << 16)
    pos = 0

    def draw(n):
        nonlocal pos
        pos += n
        return x[pos - n:pos]
    return draw


def main():
    out = sys.stdout.buffer
    n = 0

    def rec(dk, c):
        nonlocal n
        out.write(dk + c + mlkem.decaps(dk, c, P))
        n += 1
    if len(sys.argv) > 1:
        with open(os.path.join(sys.argv[1], "ML-KEM-encapDecap-FIPS203.json")) as f:
            for g in json.load(f)["testGroups"]:
                if g["parameterSet"] != "ML-KEM-512" or g.get("function") != "decapsulation":
                    continue
                for t in g["tests"]:
                    dk, c, k = bytes.fromhex(t["dk"]), bytes.fromhex(t["c"]), bytes.fromhex(t["k"])
                    assert mlkem.decaps(dk, c, P) == k
                    out.write(dk + c + k)
                    n += 1
    draw = stream(b"masked-decaps")
    for _ in range(6):
        d, z, m = draw(32), draw(32), draw(32)
        ek, dk = mlkem.keygen(d, z, P)
        K, c = mlkem.encaps(ek, m, P)
        rec(dk, c)
        bad = bytearray(c)
        bad[100] ^= 0x5A
        rec(dk, bytes(bad))
        bad = bytearray(c)
        bad[700] ^= 0x01                                   # a low-bit flip in v: within the noise, m' unchanged
        rec(dk, bytes(bad))
        rec(dk, draw(len(c)))
    print(f"{n} vectors", file=sys.stderr)


if __name__ == "__main__":
    main()
