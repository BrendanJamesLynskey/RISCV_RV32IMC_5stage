#!/usr/bin/env python3
"""Constrained-random instruction stream generator for BRV32P (RV32IMC + Zicsr, and A on request).

Usage: gen_random.py <seed> [blocks] [amo] [calls] [zb] [zc] [--irq] > test.S

With --irq (stage V4) the same program carries an interrupt environment: a handler for the timer and the
external interrupt, and an initialisation block that runs only when a flag word in memory is non-zero. Spike
and the plain run leave the flag at 0, so for them the program is the V2 program plus a few instructions; the
UVM bench patches the flag, the timer periods and the enables into memory before the run (tests/uvm). The
handler keeps x29-x31 to itself and never touches the program's registers.

With amo, A-extension blocks are added (LR/SC pairs and AMOs). amo and --irq are not combined: a trap clears
the reservation on the core and not in Spike, so an interrupt between an LR and its SC would differ from Spike.

With zb, a bitmanip block is added (the B extension: Zba, Zbb and Zbs); needs _zba_zbb_zbs on both sides.
With zc, a zcb block is added (Zcb's 16-bit loads, stores, extensions, c.not and c.mul, and Zicond's czero.eqz and czero.nez);
needs _zcb_zicond on both sides, and _zba_zbb_zbs as well (c.sext.b and the other Zcb extensions are Zbb's).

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
  amo      (only with the third argument "amo"; the seeds without it are unchanged) LR/SC pairs,
           failing SCs, every AMO operation with the register forms, AMOs next to loads, stores and
           dependent instructions, misaligned A accesses; needs rv32imac on both sides
  call     (only with the argument "calls"; the seeds without it are unchanged) calls and returns for the
           return-address stack and the BTB: subroutines nested up to seven deep (deeper than the stack),
           called by jal, c.jal, jalr and c.jalr through x1 or x5, returning by ret, c.jr or jr x5; a
           coroutine swap (jalr x1, 0(x5) / jalr x5, 0(x1)); calls in loops, calls skipped by a forward
           branch (a call on the wrong path), an ECALL inside a subroutine, and tail jumps. Subroutines are
           placed after the pass sequence; x2 is their stack pointer, x1 and x5 their links

  bitmanip (only with the argument "zb"; the seeds without it are unchanged) every Zba, Zbb and Zbs instruction
           on corner-value registers, in chains (each result feeds the next instruction, from EX, MEM and
           WB), as the operand of a branch, as the address of a load, behind a multiply, a divide and a
           load, with shift amounts 0 to 31 (and above 31 in a register: only the low five bits count)

  zcb      (only with the argument "zc"; the seeds without it are unchanged) Zcb and Zicond: c.lbu, c.lhu, c.lh, c.sb and
           c.sh on the data buffer (offsets 0 to 3, halves 0 and 2), c.zext.b, c.sext.b, c.zext.h, c.sext.h, c.not and c.mul
           on corner-value registers, in chains, straight behind a load, as a branch operand, mixed with 32-bit
           instructions so those straddle fetch words; czero.eqz and czero.nez with the condition zero and non-zero,
           the result used at once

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
ZB_RR = ["sh1add", "sh2add", "sh3add", "andn", "orn", "xnor", "max", "maxu", "min", "minu", "rol", "ror",
         "bclr", "bext", "binv", "bset"]
ZB_RI = ["rori", "bclri", "bexti", "binvi", "bseti"]
ZB_R1 = ["clz", "ctz", "cpop", "sext.b", "sext.h", "zext.h", "orc.b", "rev8"]
BR = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]
BUF_WORDS = 64


class Gen:
    def __init__(self, seed, blocks, amo=False, irq=False, calls=False, zb=False, zc=False):
        if amo and irq:
            raise SystemExit("gen_random.py: amo and --irq are not combined (a trap clears the reservation on the core, not in Spike)")
        self.amo = amo
        self.irq = irq
        if amo:
            self.CATS = self.CATS + [("amo", 4)]
        self.calls = calls
        if calls:
            self.CATS = self.CATS + [("call", 4)]
        self.zb = zb
        if zb:
            self.CATS = self.CATS + [("bitmanip", 5)]
        self.zc = zc
        if zc:
            self.CATS = self.CATS + [("zcb", 5)]
        self.subs = []                 # subroutine bodies, placed after the pass sequence
        self.nsub = 0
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

    def regx(self, *excl):
        """A pool register that is not one of excl"""
        while True:
            x = self.reg()
            if x not in excl:
                return x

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

    def b_bitmanip(self):
        a, b = self.reg(), self.reg()
        for _ in range(self.r.randint(4, 12)):
            k = self.r.random()
            src2 = self.r.choice([a, b, self.reg()])
            if k < 0.5:
                self.e(f"{self.r.choice(ZB_RR)} {a}, {self.r.choice([a, b])}, {src2}")      # chained: a feeds the next
            elif k < 0.65:
                self.e(f"{self.r.choice(ZB_RI)} {self.r.choice([a, b])}, {a}, {self.r.randint(0, 31)}")
            elif k < 0.85:
                self.e(f"{self.r.choice(ZB_R1)} {self.r.choice([a, b])}, {self.r.choice([a, b, self.reg()])}")
            elif k < 0.92:
                self.e(f"{self.r.choice(RR[:10])} {a}, {a}, {b}")                            # a base instruction between
            else:
                self.e(f"{self.r.choice(['mul', 'div', 'remu'])} {b}, {a}, {src2}")         # an M result into a B operand
                self.e(f"{self.r.choice(ZB_RR)} {a}, {b}, {src2}")
            if self.r.random() < 0.15:
                self.e("nop")
        # a B result as a branch operand, as an address, and as a value two and three instructions later
        c = self.reg()
        self.e(f"{self.r.choice(ZB_RR)} {c}, {a}, {b}")
        lbl = self.label()
        self.e(f"{self.r.choice(BR)} {c}, {self.reg()}, {lbl}")
        self.e(f"{self.r.choice(ZB_R1)} {self.reg()}, {c}")
        self.out.append(lbl + ":")
        d = self.regx(c)
        if self.r.random() < 0.5:
            self.e(f"andi {d}, {c}, 0x3f")
            self.e(f"sh2add {d}, {d}, x8")              # x8 + 4 * (c & 63): a word in the data buffer
        else:
            self.e(f"andi {d}, {c}, 0xfc")
            self.e(f"add {d}, {d}, x8")
        self.e(f"lw {self.reg()}, 0({d})")
        self.e(f"{self.r.choice(ZB_RR)} {self.reg()}, {c}, {a}")
        self.e("nop")
        self.e(f"{self.r.choice(ZB_R1)} {self.reg()}, {c}")
        # a load into a B operand (the load-use stall), then the B result stored
        ld = self.regx(a)
        self.e(f"lw {ld}, {self.r.randrange(0, BUF_WORDS * 4, 4)}(x8)")
        self.e(f"{self.r.choice(ZB_RR)} {a}, {ld}, {b}")
        self.e(f"sw {a}, {self.r.randrange(0, BUF_WORDS * 4, 4)}(x8)")

    def b_zcb(self):
        r = self.r
        def c(): return f"x{r.choice(CPOOL)}"          # a register a compressed instruction can name, not the buffer base x8
        a, b = c(), c()
        for _ in range(r.randint(5, 12)):
            k = r.random()
            if k < 0.2:
                self.e(f"c.lbu {c()}, {r.randint(0, 3)}(x8)")
            elif k < 0.3:
                self.e(f"{r.choice(['c.lhu', 'c.lh'])} {c()}, {r.choice([0, 2])}(x8)")
            elif k < 0.4:
                self.e(f"c.sb {c()}, {r.randint(0, 3)}(x8)")
            elif k < 0.5:
                self.e(f"c.sh {c()}, {r.choice([0, 2])}(x8)")
            elif k < 0.7:
                self.e(f"{r.choice(['c.zext.b', 'c.sext.b', 'c.zext.h', 'c.sext.h', 'c.not'])} {r.choice([a, b])}")
            elif k < 0.78:
                self.e(f"c.mul {r.choice([a, b])}, {r.choice([a, b, c()])}")
            elif k < 0.9:
                self.e(f"{r.choice(['czero.eqz', 'czero.nez'])} {self.reg()}, {self.reg()}, {r.choice([self.reg(), self.reg(), 'x0'])}")
            else:
                self.e(f"{r.choice(RR[:10])} {r.choice([a, b])}, {a}, {b}")      # a 32-bit instruction between, so some straddle
            if r.random() < 0.2:
                self.e("c.nop")
        d = self.reg()
        self.e(f"{r.choice(['czero.eqz', 'czero.nez'])} {d}, {a}, {b}")
        lbl = self.label()
        self.e(f"{r.choice(BR)} {d}, {self.reg()}, {lbl}")
        self.e(f"c.not {a}")
        self.out.append(lbl + ":")
        self.e(f"c.lbu {a}, {r.randint(0, 3)}(x8)")                # a load straight into a use
        self.e(f"c.zext.h {a}")
        self.e(f"c.mul {a}, {b}")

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

    # ---- calls and returns (with "calls")
    def sub_body(self, keep):
        """A few instructions that leave the registers in keep alone (the links, the loop counter is not in the pool)"""
        for _ in range(self.r.randint(0, 3)):
            k = self.r.random()
            if k < 0.6:
                self.e(f"{self.r.choice(RR[:10])} {self.regx(*keep)}, {self.reg()}, {self.reg()}")
            elif k < 0.8:
                self.e(f"lw {self.regx(*keep)}, {self.r.randrange(0, BUF_WORDS * 4, 4)}(x8)")
            else:                                              # a forward branch inside the subroutine
                skip = self.label()
                self.e(f"{self.r.choice(BR)} {self.reg()}, {self.reg()}, {skip}")
                self.e(f"{self.r.choice(RR[:10])} {self.regx(*keep)}, {self.reg()}, {self.reg()}")
                self.out.append(f"{skip}:")

    def call_to(self, name, link):
        """A call of name through link (x1 or x5), in one of the encodings"""
        k = self.r.random()
        if link == "x1" and k < 0.2:
            self.e(f"c.jal {name}")
        elif k < 0.6:
            self.e(f"jal {link}, {name}")
        else:                                                  # through a register: jalr, or c.jalr for x1
            r = self.regx("x5")
            self.e(f"la {r}, {name}")
            if link == "x1" and self.r.random() < 0.4:
                self.e(f"c.jalr {r}")
            else:
                self.e(f"jalr {link}, 0({r})")

    def make_sub(self, depth, link="x1"):
        """A subroutine returning through link; with depth > 0 it may call another, nested one. Returns its name."""
        self.nsub += 1
        name = f"rnd_sub{self.nsub}"
        saved, self.out = self.out, []
        keep = ("x5",)
        self.out.append(f"{name}:")
        nested = depth > 0 and self.r.random() < 0.75
        if nested:                                             # save the link: the nested call overwrites it
            self.e("addi x2, x2, -16")
            self.e(f"sw {link}, 12(x2)")
        self.sub_body(keep)
        if self.r.random() < 0.1:                              # an exception inside a subroutine
            self.e(".option push")
            self.e(".option norvc")
            self.e("ecall")
            self.e(".option pop")
        if nested:
            inner = "x5" if self.r.random() < 0.2 else "x1"
            self.call_to(self.make_sub(depth - 1, inner), inner)
            self.sub_body(keep)
            self.e(f"lw {link}, 12(x2)")
            self.e("addi x2, x2, 16")
        if link == "x5":
            self.e("jr x5")                                    # jalr x0, 0(x5): a return through x5
        else:
            self.e(self.r.choice(["ret", "jalr x0, 0(x1)", "c.jr x1"]))
        body, self.out = self.out, saved
        self.subs += body
        return name

    def b_call(self):
        k = self.r.random()
        if k < 0.35:                                           # a call, nested up to 7 deep
            self.call_to(self.make_sub(self.r.randint(0, 6)), "x1")
        elif k < 0.55:                                         # calls in a loop: the BTB and the stack learn them
            name = self.make_sub(self.r.randint(0, 5))
            top = self.label()
            self.e(f"li x28, {self.r.randint(2, 6)}")
            self.out.append(f"{top}:")
            self.call_to(name, "x1")
            self.e("addi x28, x28, -1")
            self.e(f"bnez x28, {top}")
        elif k < 0.7:                                          # a call on a path a branch skips (fetched on a wrong path)
            name = self.make_sub(self.r.randint(0, 3))
            skip = self.label()
            self.e(f"{self.r.choice(BR)} {self.reg()}, {self.reg()}, {skip}")
            self.call_to(name, "x1")
            self.out.append(f"{skip}:")
            self.e(f"{self.r.choice(RR[:10])} {self.reg()}, {self.reg()}, {self.reg()}")
        elif k < 0.8:                                          # x5 as the link register
            self.call_to(self.make_sub(self.r.randint(0, 3), "x5"), "x5")
        elif k < 0.9:                                          # a coroutine swap: pop then push, both ways
            self.nsub += 1
            co, back = f"rnd_co{self.nsub}", self.label()
            self.e(f"jal x5, {co}")                            # push
            self.e(f"jalr x5, 0(x1)")                          # rd = x5, rs1 = x1: pop, then push; back into the coroutine
            self.e(f"{self.r.choice(RR[:10])} {self.regx('x5')}, {self.reg()}, {self.reg()}")
            saved, self.out = self.out, []
            self.out.append(f"{co}:")
            self.sub_body(("x5",))
            self.e("jalr x1, 0(x5)")                           # rd = x1, rs1 = x5: pop, then push; back to the caller
            self.sub_body(("x5",))
            self.e("jr x5")                                    # pop: back after the caller's jalr x5, 0(x1)
            self.subs += self.out
            self.out = saved
        else:                                                  # a tail jump: a subroutine that jumps into another's body
            name = self.make_sub(0)
            self.nsub += 1
            tail = f"rnd_tail{self.nsub}"
            saved, self.out = self.out, []
            self.out.append(f"{tail}:")
            self.sub_body(("x5",))
            self.e(f"j {name}")                                # jal x0: no stack action; name returns to our caller
            self.subs += self.out
            self.out = saved
            self.call_to(tail, "x1")

    AMO_OPS = ["amoswap.w", "amoadd.w", "amoxor.w", "amoand.w", "amoor.w", "amomin.w", "amomax.w", "amominu.w", "amomaxu.w"]
    AQRL = ["", "", "", ".aq", ".rl", ".aqrl"]

    def aword(self):
        return self.r.randrange(0, BUF_WORDS * 4, 4)

    def b_amo(self):
        """A-extension traffic. An LR is always closed by an SC in the same block, and nothing that
        can trap sits between them, so the reservation is clear at the end of every block (the core
        clears it on a trap and Spike does not; the generator avoids depending on that)."""
        for _ in range(self.r.randint(2, 5)):
            k = self.r.random()
            p = self.reg()
            self.e(f"addi {p}, x8, {self.aword()}")
            if k < 0.45:                                       # an AMO, register forms and neighbours
                op = self.r.choice(self.AMO_OPS) + self.r.choice(self.AQRL)
                rd = self.r.choice([self.reg(), self.reg(), "x0", p])
                rs2 = self.r.choice([self.reg(), rd if rd != "x0" else self.reg(), p])
                f = self.r.random()
                if f < 0.25:
                    self.e(f"sw {self.reg()}, {self.aword()}(x8)")          # store, maybe to the same word, just before
                elif f < 0.4:
                    self.e(f"lw {self.regx(p)}, {self.aword()}(x8)")        # a load whose result a later instruction may use
                self.e(f"{op} {rd}, {rs2}, ({p})")
                g = self.r.random()
                if rd == p:
                    pass                                                    # p now holds the old data, not an address
                elif g < 0.35:
                    self.e(f"add {self.reg()}, {rd}, {self.reg()}")         # dependent use right after
                elif g < 0.5:
                    self.e(f"lw {self.reg()}, 0({p})")                      # load of the word just written
                elif g < 0.6:
                    self.e(f"sw {rd}, {self.aword()}(x8)")                  # result as store data
                elif g < 0.7:
                    self.e("c.nop")                                         # a 16-bit instruction: the next 32-bit one straddles
            elif k < 0.8:                                      # an LR/SC pair, with ALU work between or none
                q = p
                if self.r.random() < 0.3:                       # SC to another word: fails
                    q = self.regx(p)
                    self.e(f"addi {q}, x8, {self.aword()}")
                keep = (p, q)                                   # the pointers must survive until the SC
                rd, rs, rr = self.regx(*keep), self.regx(*keep), self.reg()
                self.e(f"lr.w{self.r.choice(self.AQRL)} {rd}, ({p})")
                if self.r.random() < 0.7:
                    self.e(f"{self.r.choice(['add', 'xor', 'sub', 'or'])} {rs}, {rd}, {self.reg()}")
                if self.r.random() < 0.25:
                    self.e(f"{self.r.choice(self.AMO_OPS)} {self.regx(*keep)}, {self.reg()}, ({p})")   # an AMO in between
                self.e(f"sc.w{self.r.choice(self.AQRL)} {rr}, {rs}, ({q})")
                if self.r.random() < 0.5:
                    self.e(f"add {self.reg()}, {rr}, {self.reg()}")         # use of the SC result
            elif k < 0.9:                                      # an SC with no reservation (every LR is closed): fails
                self.e(f"sc.w {self.reg()}, {self.reg()}, ({p})")
            else:                                              # a misaligned A access: traps, the handler skips it
                self.e(".option push")
                self.e(".option norvc")
                self.e(f"addi {p}, x8, {self.aword() + self.r.choice([1, 2, 3])}")
                form = self.r.random()
                if form < 0.3:
                    self.e(f"lr.w {self.reg()}, ({p})")
                elif form < 0.5:
                    self.e(f"sc.w {self.reg()}, {self.reg()}, ({p})")
                else:
                    self.e(f"{self.r.choice(self.AMO_OPS)} {self.reg()}, {self.reg()}, ({p})")
                self.e(".option pop")

    def irq_init(self):
        """Runs only if irq_ctx[8] != 0: timer and GPIO interrupt enables. Between the two labels the bench's
        scoreboard does not compare with Spike (Spike skips the block)."""
        o = self.out
        self.e("la x5, irq_ctx")
        o.append("irq_flag_load:")
        self.e("lw x6, 32(x5)")                     # the one instruction whose result differs between the core and Spike
        self.e("beqz x6, .Lirq_off")
        o.append("irq_init_start:")
        self.e("lw x29, 64(x5)")                    # first timer period; 0 leaves the timer off
        self.e("beqz x29, .Lirq_notimer")
        self.e("li x30, 0x20000200")
        self.e("sw zero, 4(x30)")                   # prescaler 0: one tick per clock
        self.e("sw x29, 8(x30)")                    # compare = the period
        self.e("sw zero, 12(x30)")                  # count = 0
        self.e("li x31, 1")
        self.e("sw x31, 0(x30)")                    # enable, no auto-reload: the handler re-arms
        o.append(".Lirq_notimer:")
        self.e("li x30, 0x20000000")
        self.e("li x31, 1")
        self.e("sw x31, 12(x30)")                   # GPIO: interrupt enable on pin 0
        self.e("lw x29, 36(x5)")
        self.e("csrw mie, x29")
        self.e("csrsi mstatus, 8")
        o.append("irq_init_end:")
        o.append(".Lirq_off:")

    def irq_handler(self):
        o = self.out
        o.append("        .align 2")
        o.append("rnd_irq:")                        # x29 = mcause; the instructions before this ran in rnd_trap
        self.e("csrr x30, mepc")                    # the bench checks this against the next pc of Spike's stream
        self.e("la x31, irq_ctx")
        self.e("andi x29, x29, 31")
        self.e("addi x29, x29, -11")
        self.e("beqz x29, .Lirq_ext")
        # timer: count, re-arm with the next period (0 stops the timer), then clear the flag. The flag is cleared
        # last: while count >= compare the timer sets it again on every tick, so clearing it first leaves it set
        self.e("lw x30, 0(x31)")
        self.e("addi x30, x30, 1")
        self.e("sw x30, 0(x31)")
        self.e("lw x30, 8(x31)")
        self.e("slli x29, x30, 2")
        self.e("add x29, x29, x31")
        self.e("lw x29, 64(x29)")
        self.e("addi x30, x30, 1")
        self.e("sw x30, 8(x31)")
        self.e("li x30, 0x20000200")
        self.e("beqz x29, .Lirq_tstop")
        self.e("sw zero, 12(x30)")
        self.e("sw x29, 8(x30)")
        self.e("j .Lirq_tdone")
        o.append(".Lirq_tstop:")
        self.e("sw zero, 0(x30)")
        o.append(".Lirq_tdone:")
        self.e("li x29, 1")
        self.e("sw x29, 16(x30)")                   # W1C the match flag
        self.e("lw x29, 16(x30)")                   # read back: an uncached store is posted, and mret before it lands re-interrupts
        self.e("lw x29, 40(x31)")                   # nested window: interrupts back on for a fixed stretch
        self.e("beqz x29, .Lirq_ret")
        self.e("csrr x30, mepc")
        self.e("sw x30, 44(x31)")
        self.e("li x30, 0x80")
        self.e("csrc mie, x30")                     # only the external interrupt may nest: one saved-mepc slot
        self.e("csrsi mstatus, 8")
        for k in range(48):                         # no register is live here: a nested handler uses x29-x31
            self.e("nop" if k % 6 else "add x0, x0, x0")
        self.e("csrci mstatus, 8")
        self.e("li x30, 0x80")
        self.e("csrs mie, x30")
        self.e("la x31, irq_ctx")
        self.e("lw x30, 44(x31)")
        self.e("csrw mepc, x30")
        o.append(".Lirq_ret:")
        self.e("mret")
        o.append(".Lirq_ext:")
        self.e("li x29, 0x20000000")
        self.e("li x30, 1")
        self.e("sw x30, 16(x29)")                   # W1C the GPIO pending bit
        self.e("lw x30, 16(x29)")                   # read back (posted store, as above)
        self.e("lw x30, 4(x31)")
        self.e("addi x30, x30, 1")
        self.e("sw x30, 4(x31)")
        self.e("mret")

    CATS = [("arith", 4), ("chain", 3), ("mem", 4), ("branch", 3), ("rvc", 3), ("csr", 1), ("trap", 1)]
    # with --irq, more CSR and trap blocks: an interrupt that lands on a CSR write or in an exception handler is the rare case
    CATS_IRQ = [("arith", 4), ("chain", 3), ("mem", 4), ("branch", 3), ("rvc", 3), ("csr", 5), ("trap", 2)]

    def program(self):
        o = self.out
        o.append('#include "riscv_test.h"')
        o.append("RVTEST_RV32M")
        o.append("RVTEST_CODE_BEGIN")
        self.e("la t0, rnd_trap")                  # replace the environment's trap handler
        self.e("csrw mtvec, t0")
        self.e("la x8, rnd_buf")
        if self.calls:
            self.e("la x2, rnd_stack_top")          # the subroutines' stack
        if self.irq:
            self.irq_init()
        for x in POOL:
            self.li_corner(f"x{x}")
        names = [c for c, w in (self.CATS_IRQ if self.irq else self.CATS) for _ in range(w)]
        for _ in range(self.blocks):
            getattr(self, "b_" + self.r.choice(names))()
            if self.r.random() < 0.2:
                self.li_corner(self.reg())
        if self.irq:
            self.e("csrci mstatus, 8")              # interrupts off: the pass sequence keeps x3 and x31 live
        self.e("RVTEST_PASS")
        o += self.subs
        o.append("        .align 2")
        o.append("rnd_trap:")                       # skip the trapping instruction: a 32-bit one (all the trap block emits)
        if self.irq:
            self.e("csrr x29, mcause")
            self.e("bltz x29, rnd_irq")             # the top bit: an interrupt, not an exception
        self.e("csrr x30, mepc")
        self.e("addi x30, x30, 4")
        self.e("csrw mepc, x30")
        self.e("mret")
        if self.irq:
            self.irq_handler()
        o.append("RVTEST_CODE_END")
        o.append("        .data")
        o.append("RVTEST_DATA_BEGIN")
        if self.irq:
            o.append("        .align 4")
            o.append("irq_ctx:")                    # 0 timer count, 1 external count, 2 next period, 8 enable, 9 mie,
            o.append("        .space 256")          # 10 nested loop count, 16.. timer periods 
        if self.calls:
            o.append("        .align 4")
            o.append("        .space 256")                # seven frames of 16 bytes, and room to spare
            o.append("rnd_stack_top:")
        o.append("        .align 4")
        o.append("rnd_buf:")
        words = [self.r.choice(CORNERS) if self.r.random() < 0.3 else self.r.getrandbits(32) for _ in range(BUF_WORDS)]
        for i in range(0, BUF_WORDS, 8):
            o.append("        .word " + ", ".join(f"0x{w:08x}" for w in words[i:i + 8]))
        o.append("RVTEST_DATA_END")
        return "\n".join(o) + "\n"


if __name__ == "__main__":
    seed = int(sys.argv[1])
    args = [a for a in sys.argv[2:] if not a.startswith("--")]
    blocks = int(args[0]) if args else 60
    sys.stdout.write(Gen(seed, blocks, amo="amo" in args[1:], irq="--irq" in sys.argv, calls="calls" in args[1:],
                         zb="zb" in args[1:], zc="zc" in args[1:]).program())
