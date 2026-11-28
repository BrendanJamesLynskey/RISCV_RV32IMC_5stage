#!/usr/bin/env python3
"""Constrained-random instruction stream generator for BRV32P (RV32IMC + Zicsr).

Usage: gen_random.py <seed> [blocks] > test.S

A small generator of our own (riscv-dv's pygen does not target a core with a
bare trap environment like this one, and needs a Python 3 stack that is not
pinned here). One seed gives one program. The program is built from blocks,
each of one category, chosen with weights:

  arith    random R/I-type ALU and M instructions on corner-value registers
  chain    back-to-back dependent instructions (ALU to ALU, MUL to use, DIV to use)
  mem      loads and stores of every width, a load followed straight away by a use
  branch   forward branches (taken and not), bounded backward loops, jal and jalr
  rvc      explicit compressed instructions, branches into and out of 16-bit code
  csr      csrrw/csrrs/csrrc (and the immediate forms) on mscratch
  trap     ecall, ebreak, a misaligned load, an illegal word: the handler skips the instruction

Every program ends by writing 1 to tohost (RVTEST_PASS). Control flow is
forward-only apart from loops with a dedicated counter, so every program stops.
Register use: x8 is the data-buffer base, x28 the loop counter, x29/x30 the
trap handler's; x3 and x31 belong to the test environment. The rest are the pool.
"""
import random
import sys

POOL = [5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21]
CPOOL = [9, 10, 11, 12, 13, 14, 15]          # registers a compressed instruction can name (x8 is the base)
CORNERS = [0, 1, 2, 0xFFFFFFFF, 0x7FFFFFFF, 0x80000000, 0x80000001, 0xFF, 0x80, 0xFFFF, 0x8000, 0x7FFF, 0xFFFF0000]
RR = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and",
      "mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"]
RI = ["addi", "slti", "sltiu", "xori", "ori", "andi"]
SH = ["slli", "srli", "srai"]
CSR_RR = ["csrrw", "csrrs", "csrrc"]
BR = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]
BUF_WORDS = 64


class Gen:
    def __init__(self, seed, blocks):
        self.r = random.Random(seed)
        self.blocks = blocks
        self.n = 0
        self.out = []

    def label(self):
        self.n += 1
        return f".L{self.n}"

    def e(self, s):
        self.out.append("        " + s)

    def reg(self):
        return f"x{self.r.choice(POOL)}"

    def creg(self):
        return f"x{self.r.choice(CPOOL)}"

    def imm12(self):
        return self.r.choice([0, 1, -1, 2047, -2048, 31, self.r.randint(-2048, 2047)])

    def li_corner(self, rd):
        v = self.r.choice(CORNERS) if self.r.random() < 0.8 else self.r.getrandbits(32)
        self.e(f"li {rd}, 0x{v:08x}")

    # ---- block categories
    def b_arith(self):
        for _ in range(self.r.randint(3, 10)):
            k = self.r.random()
            if k < 0.55:
                self.e(f"{self.r.choice(RR)} {self.reg()}, {self.reg()}, {self.reg()}")
            elif k < 0.8:
                self.e(f"{self.r.choice(RI)} {self.reg()}, {self.reg()}, {self.imm12()}")
            elif k < 0.92:
                self.e(f"{self.r.choice(SH)} {self.reg()}, {self.reg()}, {self.r.randint(0, 31)}")
            else:
                self.e(f"{self.r.choice(['lui', 'auipc'])} {self.reg()}, {self.r.randint(0, 0xFFFFF)}")
        if self.r.random() < 0.5:
            self.li_corner(self.reg())

    def b_chain(self):
        # each instruction reads the previous one's result: forwarding from EX, MEM and WB, mul/div use
        a, b = self.reg(), self.reg()
        for _ in range(self.r.randint(3, 8)):
            op = self.r.choice(RR)
            src2 = self.r.choice([a, b, self.reg()])
            self.e(f"{op} {a}, {a}, {src2}")
            if self.r.random() < 0.4:
                self.e(f"{self.r.choice(RI)} {b}, {a}, {self.imm12()}")
        # result two and three instructions later
        c = self.reg()
        self.e(f"add {c}, {a}, {b}")
        self.e("nop")
        self.e(f"xor {self.reg()}, {c}, {a}")
        self.e("nop"); self.e("nop")
        self.e(f"or {self.reg()}, {c}, {b}")

    def b_mem(self):
        for _ in range(self.r.randint(3, 8)):
            k = self.r.random()
            w = self.r.choice(["b", "h", "w"])
            size = {"b": 1, "h": 2, "w": 4}[w]
            off = self.r.randrange(0, BUF_WORDS * 4, size)
            if k < 0.45:
                ld = {"b": self.r.choice(["lb", "lbu"]), "h": self.r.choice(["lh", "lhu"]), "w": "lw"}[w]
                rd = self.reg()
                self.e(f"{ld} {rd}, {off}(x8)")
                if self.r.random() < 0.7:                      # load-use
                    self.e(f"{self.r.choice(['add', 'xor', 'sub', 'mul'])} {self.reg()}, {rd}, {self.reg()}")
                if self.r.random() < 0.2:                      # load feeding a store's data and a branch
                    self.e(f"sw {rd}, {self.r.randrange(0, BUF_WORDS * 4, 4)}(x8)")
            elif k < 0.9:
                self.e(f"s{w} {self.reg()}, {off}(x8)")
                if self.r.random() < 0.4:                      # store then load of the same word
                    self.e(f"lw {self.reg()}, {off & ~3}(x8)")
            else:                                              # pointer in a register: address generation from a computed base
                p = self.reg()
                self.e(f"addi {p}, x8, {self.r.randrange(0, BUF_WORDS * 4 - 8, 4)}")
                self.e(f"lw {self.reg()}, 4({p})")

    def b_branch(self):
        k = self.r.random()
        if k < 0.5:                                            # forward branch over a short block
            skip = self.label()
            self.e(f"{self.r.choice(BR)} {self.reg()}, {self.reg()}, {skip}")
            for _ in range(self.r.randint(1, 4)):
                self.e(f"{self.r.choice(RR[:10])} {self.reg()}, {self.reg()}, {self.reg()}")
            self.out.append(f"{skip}:")
        elif k < 0.8:                                          # bounded loop: the predictor learns it
            top = self.label()
            self.e(f"li x28, {self.r.randint(2, 9)}")
            self.out.append(f"{top}:")
            for _ in range(self.r.randint(1, 3)):
                self.e(f"{self.r.choice(RR[:10])} {self.reg()}, {self.reg()}, {self.reg()}")
            self.e("addi x28, x28, -1")
            self.e(f"bnez x28, {top}")
        elif k < 0.9:                                          # jal over a block
            skip = self.label()
            self.e(f"jal {self.reg()}, {skip}")
            self.e("addi x0, x0, 0")
            self.out.append(f"{skip}:")
        else:                                                  # jalr through a register
            tgt = self.label()
            r = self.reg()
            self.e(f"la {r}, {tgt}")
            self.e(f"jalr {self.reg()}, 0({r})")
            self.e(f"{self.r.choice(RR[:10])} {self.reg()}, {self.reg()}, {self.reg()}")
            self.out.append(f"{tgt}:")

    def b_rvc(self):
        for _ in range(self.r.randint(3, 8)):
            k = self.r.random()
            a, b = self.creg(), self.creg()
            if k < 0.15:
                self.e(f"c.li {self.reg()}, {self.r.randint(-32, 31)}")
            elif k < 0.3:
                self.e(f"c.addi {self.reg()}, {self.r.choice([-32, -1, 1, 31])}")
            elif k < 0.45:
                self.e(f"c.mv {self.reg()}, {self.reg()}")
            elif k < 0.6:
                self.e(f"c.add {a}, {b}")
            elif k < 0.7:
                self.e(f"{self.r.choice(['c.and', 'c.or', 'c.xor', 'c.sub'])} {a}, {b}")
            elif k < 0.8:
                if self.r.random() < 0.5:
                    self.e(f"c.slli {self.reg()}, {self.r.randint(1, 31)}")
                else:
                    self.e(f"{self.r.choice(['c.srli', 'c.srai'])} {a}, {self.r.randint(1, 31)}")
            elif k < 0.9:
                self.e(f"c.lw {a}, {self.r.randrange(0, 128, 4)}(x8)")
            else:
                self.e(f"c.sw {a}, {self.r.randrange(0, 128, 4)}(x8)")
        # compressed branches: 16-bit branches to a label, then a 32-bit instruction on a halfword boundary
        skip = self.label()
        r = self.creg()
        self.e(f"{self.r.choice(['c.beqz', 'c.bnez'])} {r}, {skip}")
        self.e("c.nop")
        self.e(f"{self.r.choice(RR)} {self.reg()}, {self.reg()}, {self.reg()}")
        self.out.append(f"{skip}:")
        self.e(f"{self.r.choice(RR)} {self.reg()}, {self.reg()}, {self.reg()}")
        skip2 = self.label()
        self.e(f"c.j {skip2}")
        self.e("c.nop")
        self.out.append(f"{skip2}:")

    def b_csr(self):
        for _ in range(self.r.randint(2, 5)):
            k = self.r.random()
            if k < 0.5:
                self.e(f"{self.r.choice(CSR_RR)} {self.reg()}, mscratch, {self.reg()}")
            elif k < 0.8:
                self.e(f"{self.r.choice(['csrrwi', 'csrrsi', 'csrrci'])} {self.reg()}, mscratch, {self.r.randint(0, 31)}")
            else:
                self.e(f"csrr {self.reg()}, mscratch")
                self.e(f"add {self.reg()}, {self.reg()}, {self.reg()}")

    def b_trap(self):
        self.e(".option push")
        self.e(".option norvc")
        k = self.r.random()
        if k < 0.3:
            self.e("ecall")
        elif k < 0.5:
            self.e("ebreak")
        elif k < 0.8:
            self.e(f"lw {self.reg()}, {self.r.choice([1, 2, 3])}(x8)")     # misaligned load
        elif k < 0.9:
            self.e(f"sw {self.reg()}, {self.r.choice([1, 2, 3])}(x8)")     # misaligned store
        else:
            self.e(".4byte 0xffffffff")                                    # illegal
        self.e(".option pop")
        self.e(f"add {self.reg()}, {self.reg()}, {self.reg()}")

    CATS = [("arith", 4), ("chain", 3), ("mem", 4), ("branch", 3), ("rvc", 3), ("csr", 1), ("trap", 1)]

    def program(self):
        o = self.out
        o.append('#include "riscv_test.h"')
        o.append("RVTEST_RV32M")
        o.append("RVTEST_CODE_BEGIN")
        self.e("la t0, rnd_trap")                  # replace the environment's trap handler
        self.e("csrw mtvec, t0")
        self.e("la x8, rnd_buf")
        for x in POOL:
            self.li_corner(f"x{x}")
        names = [c for c, w in self.CATS for _ in range(w)]
        for _ in range(self.blocks):
            getattr(self, "b_" + self.r.choice(names))()
            if self.r.random() < 0.2:
                self.li_corner(self.reg())
        self.e("RVTEST_PASS")
        o.append("        .align 2")
        o.append("rnd_trap:")                       # skip the trapping instruction: a 32-bit one (all the trap block emits)
        self.e("csrr x30, mepc")
        self.e("addi x30, x30, 4")
        self.e("csrw mepc, x30")
        self.e("mret")
        o.append("RVTEST_CODE_END")
        o.append("        .data")
        o.append("RVTEST_DATA_BEGIN")
        o.append("        .align 4")
        o.append("rnd_buf:")
        words = [self.r.choice(CORNERS) if self.r.random() < 0.3 else self.r.getrandbits(32) for _ in range(BUF_WORDS)]
        for i in range(0, BUF_WORDS, 8):
            o.append("        .word " + ", ".join(f"0x{w:08x}" for w in words[i:i + 8]))
        o.append("RVTEST_DATA_END")
        return "\n".join(o) + "\n"


if __name__ == "__main__":
    seed = int(sys.argv[1])
    blocks = int(sys.argv[2]) if len(sys.argv) > 2 else 60
    sys.stdout.write(Gen(seed, blocks).program())
