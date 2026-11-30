#!/usr/bin/env python3
"""gen_soak.py — one soak program: a constrained-random stream (tests/random/gen_random.py's blocks) that ends by
storing a signature, and the host's side of what the ROM does with it.

    gen_soak.py <seed> [--config NAME] [--blocks N] [--reps K] > prog.S

The program runs at 0x8000_4000 (after the loader ROM), sets every register to a corner value, runs `blocks` random
blocks `reps` times over (an outer loop on x27: the run is long enough for interrupts to land, the upload is not),
then stores x1..x31 and mscratch after the 64-word data buffer (rnd_buf) and jumps to ROM_DONE. The signature is
those 96 words; its hash (the ROM's, sig_hash below) is what the board reports with the words themselves.
Exceptions (the trap blocks) go to the program's own handler; interrupts are the ROM's and invisible.

Configurations mix the block categories and the operations the blocks draw from (CONFIGS).
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tests", "random"))
import gen_random as G  # noqa: E402

SIG_WORDS = 96            # rnd_buf (64) + x1..x31 + mscratch (32)

MULDIV = ["mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"]
DIVS = ["div", "divu", "rem", "remu"]
ALU = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"]

# name: (category weights, RR operation list, blocks range, reps range, note)
CONFIGS = {
    "mixed":  ({"arith": 4, "chain": 3, "mem": 4, "branch": 3, "rvc": 3, "csr": 1, "trap": 1}, G.RR, (30, 90), (1, 400)),
    "alu":    ({"arith": 8, "chain": 6, "mem": 1, "branch": 1, "rvc": 1, "csr": 1, "trap": 0}, G.RR, (30, 90), (1, 600)),
    "mem":    ({"arith": 1, "chain": 1, "mem": 12, "branch": 1, "rvc": 2, "csr": 0, "trap": 1}, G.RR, (30, 90), (1, 600)),
    "branch": ({"arith": 1, "chain": 1, "mem": 1, "branch": 10, "rvc": 2, "csr": 0, "trap": 1}, G.RR, (30, 90), (1, 600)),
    "div":    ({"arith": 5, "chain": 6, "mem": 1, "branch": 2, "rvc": 0, "csr": 0, "trap": 0}, MULDIV * 4 + ALU, (20, 60), (1, 300)),
    "rvc":    ({"arith": 1, "chain": 1, "mem": 2, "branch": 2, "rvc": 12, "csr": 0, "trap": 0}, G.RR, (30, 90), (1, 600)),
    "csr":    ({"arith": 2, "chain": 1, "mem": 2, "branch": 1, "rvc": 1, "csr": 10, "trap": 6}, G.RR, (30, 90), (1, 600)),
}
# A extension: the generator's b_amo block gives an "amo" configuration. No "trap" blocks and no timer interrupts
# (soak.py turns them off for it): a trap or an interrupt clears the LR/SC reservation on the core and not in Spike.
HAS_AMO = hasattr(G.Gen, "b_amo")
if HAS_AMO:
    CONFIGS["amo"] = ({"arith": 3, "chain": 2, "mem": 3, "branch": 2, "rvc": 1, "csr": 1, "trap": 0, "amo": 8}, G.RR, (30, 90), (1, 300))


def config_for(seed, names=None):
    names = names or sorted(CONFIGS)
    return names[seed % len(names)]


def sig_hash(words):
    """The ROM's hash over the signature words (soak_rom.c sig_hash)."""
    h = 0x811C9DC5
    for w in words:
        h = ((h ^ w) * 0x01000193) & 0xFFFFFFFF
        h ^= h >> 15
    return h


class SoakGen(G.Gen):
    def __init__(self, seed, blocks, reps, weights, rr):
        super().__init__(seed, blocks, irq=False)
        self.reps, self.weights, self.rr = reps, weights, rr

    def program(self):
        o = self.out
        saved = G.RR
        G.RR = self.rr                       # the blocks read the module's operation list
        try:
            o.append("        .section .text.init")
            o.append("        .globl _start")
            o.append("_start:")
            self.e("csrw mscratch, x0")                 # CSR state persists between programs: start from the reset value
            self.e("la x8, rnd_buf")
            for x in range(1, 32):
                if x != 8:
                    self.li_corner(f"x{x}")
            self.e(f"li x27, {self.reps}")
            o.append(".Lsoak_top:")
            names = [c for c, w in self.weights.items() for _ in range(w)]
            for _ in range(self.blocks):
                getattr(self, "b_" + self.r.choice(names))()
                if self.r.random() < 0.2:
                    self.li_corner(self.reg())
        finally:
            G.RR = saved
        self.e("addi x27, x27, -1")
        self.e("bnez x27, .Lsoak_again")
        self.e("j .Lsoak_exit")
        o.append(".Lsoak_again:")
        self.e("j .Lsoak_top")
        o.append(".Lsoak_exit:")
        self.e("csrci mstatus, 8")                 # interrupts off before the signature
        for i in range(31):
            self.e(f"sw x{i + 1}, {256 + 4 * i}(x8)")
        self.e("csrr x31, mscratch")
        self.e("sw x31, 380(x8)")
        self.e("j ROM_DONE")
        o.append("        .align 2")
        o.append("        .globl rnd_trap")
        o.append("rnd_trap:")                       # skip the trapping instruction: a 32-bit one (all the trap block emits)
        self.e("csrr x30, mepc")
        self.e("addi x30, x30, 4")
        self.e("csrw mepc, x30")
        self.e("mret")
        o.append("        .data")
        o.append("        .align 4")
        o.append("        .globl rnd_buf")
        o.append("rnd_buf:")
        words = [self.r.choice(G.CORNERS) if self.r.random() < 0.3 else self.r.getrandbits(32) for _ in range(G.BUF_WORDS)]
        for i in range(0, G.BUF_WORDS, 8):
            o.append("        .word " + ", ".join(f"0x{w:08x}" for w in words[i:i + 8]))
        o.append("rnd_sig:")
        o.append("        .space 128")
        return "\n".join(o) + "\n"


def make(seed, config=None, blocks=None, reps=None, max_reps=None, max_blocks=None):
    """-> (asm text, dict describing the generator configuration)"""
    config = config or config_for(seed)
    weights, rr, brange, rrange = CONFIGS[config]
    r = random.Random(("soak", seed, config).__repr__())     # the shape of the program, apart from its content
    nb = blocks or r.randint(*brange)
    if max_blocks:
        nb = min(nb, max_blocks)
    # reps: log-uniform, so short and long runs both occur
    lo, hi = rrange
    k = reps or int(lo * (hi / lo) ** r.random())
    if max_reps:
        k = min(k, max_reps)
    g = SoakGen(seed, nb, k, weights, rr)
    return g.program(), {"config": config, "blocks": nb, "reps": k, "weights": weights}


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("seed", type=int)
    ap.add_argument("--config")
    ap.add_argument("--blocks", type=int)
    ap.add_argument("--reps", type=int)
    a = ap.parse_args()
    asm, info = make(a.seed, a.config, a.blocks, a.reps)
    sys.stderr.write(repr(info) + "\n")
    sys.stdout.write(asm)
