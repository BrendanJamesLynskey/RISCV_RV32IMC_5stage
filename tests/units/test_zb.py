"""B-extension and Zicond bench (zk_unit): every Zba, Zbb and Zbs instruction, the Zbkb ones Zbb shares, and czero.eqz and czero.nez, against the
Python model of the RISC-V bit-manipulation specification, with Hypothesis stimulus and operand-corner coverage."""
import random

import cocotb
from cocotb.triggers import Timer
from hypothesis import strategies as st

import refmodels as ref
from bench_util import Cover, M32, draw, u32

OP_REG, OP_IMM = ref.OP_REG, ref.OP_IMM


def r(f7, f3, rs2=0):   # an R-type word with the given funct7, funct3 and rs2 field (rd = 5, rs1 = 4)
    return (f7 << 25) | (rs2 << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | OP_REG


def i(f7, f3, shamt=0):   # an OP-IMM word with funct7 (the top seven immediate bits) and a 5-bit field
    return (f7 << 25) | (shamt << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | OP_IMM


# name: (word builder given a shift amount / unused, kind); register forms use b as operand, immediate forms the shamt
REG = {"sh1add": r(0x10, 2), "sh2add": r(0x10, 4), "sh3add": r(0x10, 6), "min": r(0x05, 4), "minu": r(0x05, 5),
       "max": r(0x05, 6), "maxu": r(0x05, 7), "bclr": r(0x24, 1), "bext": r(0x24, 5), "binv": r(0x34, 1),
       "bset": r(0x14, 1), "andn": r(0x20, 7), "orn": r(0x20, 6), "xnor": r(0x20, 4), "ror": r(0x30, 5),
       "rol": r(0x30, 1), "zext.h": r(0x04, 4), "czero.eqz": r(0x07, 5), "czero.nez": r(0x07, 7)}
IMM = {"bclri": (0x24, 1), "bexti": (0x24, 5), "binvi": (0x34, 1), "bseti": (0x14, 1), "rori": (0x30, 5)}
UNARY = {"clz": i(0x30, 1, 0), "ctz": i(0x30, 1, 1), "cpop": i(0x30, 1, 2), "sext.b": i(0x30, 1, 4),
         "sext.h": i(0x30, 1, 5), "orc.b": i(0x14, 5, 7), "rev8": i(0x34, 5, 24)}


async def run(dut, x, a, b):
    dut.insn.value, dut.a.value, dut.b.value = x, a, b
    await Timer(1, "ns")
    return int(dut.result.value)


def corner_operands():
    out = [0, 1, M32, 0x8000_0000, 0x7FFF_FFFF, 0x0000_0080, 0x0000_8000, 0x8000_0000 | 0x80, 0x00FF_00FF, 0xFF00_0000,
           0x0000_00FF, 0x0000_FF00, 0x0001_0000, 0x1234_5678, 0x8BAD_F00D]
    out += [1 << k for k in range(32)] + [M32 >> k for k in range(32)] + [(M32 << k) & M32 for k in range(32)]
    return out


@cocotb.test()
async def b_extension_all(dut):
    """Every B-extension instruction on Hypothesis vectors, the walking-one and run-of-ones operands, and every shift amount."""
    cov = Cover("zb")
    names = list(REG) + list(IMM) + list(UNARY)
    cov.declare("insn", names)
    cov.declare("operand", ["b0_czero", "bnz_czero", "a0", "a_ones", "a_msb", "b_sh0", "b_sh31", "b_sh_over31", "a_lt_b_signed", "a_lt_b_unsigned",
                            "a_gt_b_signed_lt_unsigned", "a_eq_b", "cpop_32", "clz_32", "ctz_32", "sext_neg", "sext_pos",
                            "sum_wraps"])
    cov.declare("result", ["zero", "msb_set"])
    vecs = []
    ops = corner_operands()
    rnd = random.Random(5)
    pairs = draw(st.tuples(u32(), u32()), 1500, seed=21)
    pairs += [(a, rnd.choice(ops)) for a in ops]                      # the corner operands against corner operands
    pairs += [(a, a) for a in ops]
    pairs += [(rnd.choice(ops), k) for k in range(40)]                # every shift amount, and above 31
    for name, base in REG.items():
        for a, b in pairs:
            vecs.append((name, base | (rnd.randrange(32) << 7), a, b))
    for name, (f7, f3) in IMM.items():
        for a, _ in pairs[:600]:
            for sh in (0, 1, 7, 15, 16, 30, 31, rnd.randrange(32)):
                vecs.append((name, i(f7, f3, sh), a, rnd.getrandbits(32)))   # b is not used by an immediate form
    for name, w in UNARY.items():
        for a in ops + [x for x, _ in pairs]:
            vecs.append((name, w, a, rnd.getrandbits(32)))
    for name, x, a, b in vecs:
        if name == "zext.h": b = 0          # zext.h is pack rd, rs1, x0: rs2 reads zero
        got = await run(dut, x, a, b)
        exp = ref.zb(x, a, b)
        assert exp is not None, f"{name} {x:#010x}: no model"
        assert got == exp, f"{name} {x:#010x} a={a:#010x} b={b:#010x}: got {got:#x}, want {exp:#x}"
        cov.hit("insn", name)
        if a == 0: cov.hit("operand", "a0")
        if a == M32: cov.hit("operand", "a_ones")
        if a >> 31: cov.hit("operand", "a_msb")
        if name in REG:
            if b & 31 == 0: cov.hit("operand", "b_sh0")
            if b & 31 == 31: cov.hit("operand", "b_sh31")
            if b > 31: cov.hit("operand", "b_sh_over31")
            if name in ("min", "max", "minu", "maxu"):
                if ref.sgn(a) < ref.sgn(b): cov.hit("operand", "a_lt_b_signed")
                if a < b: cov.hit("operand", "a_lt_b_unsigned")
                if ref.sgn(a) < ref.sgn(b) and a > b or ref.sgn(a) > ref.sgn(b) and a < b: cov.hit("operand", "a_gt_b_signed_lt_unsigned")
                if a == b: cov.hit("operand", "a_eq_b")
            if name.startswith("sh") and name.endswith("add") and (a << int(name[2]) & M32) + b > M32: cov.hit("operand", "sum_wraps")
        if name.startswith("czero"):
            cov.hit("operand", "b0_czero" if b == 0 else "bnz_czero")
        if name == "cpop" and a == M32: cov.hit("operand", "cpop_32")
        if name == "clz" and a == 0: cov.hit("operand", "clz_32")
        if name == "ctz" and a == 0: cov.hit("operand", "ctz_32")
        if name == "sext.b" or name == "sext.h":
            cov.hit("operand", "sext_neg" if (a >> (7 if name == "sext.b" else 15)) & 1 else "sext_pos")
        cov.hit("result", "zero" if got == 0 else "msb_set") if got == 0 or got >> 31 else None
    cov.close()
