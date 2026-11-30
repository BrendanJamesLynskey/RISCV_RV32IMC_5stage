"""ALU unit bench: every operation against the Python model, with Hypothesis stimulus and operand-corner coverage."""
import cocotb
from cocotb.triggers import Timer
from hypothesis import strategies as st

import refmodels as ref
from bench_util import Cover, M32, draw, u32


async def apply(dut, op, a, b):
    dut.op.value, dut.a.value, dut.b.value = op, a, b
    await Timer(1, "ns")
    return int(dut.result.value), int(dut.zero.value)


@cocotb.test()
async def alu_random_all_ops(dut):
    """3000 Hypothesis vectors over all 11 operations plus the 5 unused op codes (which must give 0)."""
    cov = Cover("alu")
    cov.declare("op", ref.ALU_OPS)
    cov.declare("operand", ["a0", "b0", "a_max", "a_min", "b_m1", "a_eq_b", "a_neg_b_pos", "sh0", "sh31"])
    cov.declare("result", ["zero", "nonzero", "msb_set"])
    vecs = draw(st.tuples(st.sampled_from(ref.ALU_OPS), u32(), u32()), 2500, seed=11)
    # same-operand and shift-amount cases are rare in uniform draws: draw them on purpose
    vecs += draw(st.tuples(st.sampled_from(ref.ALU_OPS), u32(), st.integers(0, 31)), 400, seed=12)
    vecs += [(o, a, a) for o, a, _ in draw(st.tuples(st.sampled_from(ref.ALU_OPS), u32(), u32()), 200, seed=13)]
    vecs += [(o, 0x7FFF_FFFF, 1) for o in ref.ALU_OPS] + [(o, 0x8000_0000, M32) for o in ref.ALU_OPS]
    for op, a, b in vecs:
        got, z = await apply(dut, op, a, b)
        exp, ez = ref.alu(op, a, b)
        assert (got, z) == (exp, ez), f"op={op:#06b} a={a:#010x} b={b:#010x}: got {got:#x}/{z}, want {exp:#x}/{ez}"
        cov.hit("op", op)
        for name, cond in (("a0", a == 0), ("b0", b == 0), ("a_max", a == 0x7FFF_FFFF), ("a_min", a == 0x8000_0000),
                           ("b_m1", b == M32), ("a_eq_b", a == b), ("a_neg_b_pos", a >> 31 and not b >> 31),
                           ("sh0", b & 31 == 0), ("sh31", b & 31 == 31)):
            if cond: cov.hit("operand", name)
        cov.hit("result", "zero" if exp == 0 else "nonzero")
        if exp >> 31: cov.hit("result", "msb_set")
    for op in (0b1001, 0b1010, 0b1011, 0b1100, 0b1110):
        got, z = await apply(dut, op, 0x1234_5678, 0x9ABC_DEF0)
        assert (got, z) == (0, 1), f"unused op {op:#06b} must give 0, got {got:#x}"
    cov.close()


@cocotb.test()
async def alu_directed_corners(dut):
    """The well-known traps: SRA of a negative number, SLT versus SLTU on the sign bit, shift amounts above 31."""
    cases = [(ref.ALU_SRA, 0x8000_0000, 31, 0xFFFF_FFFF), (ref.ALU_SRL, 0x8000_0000, 31, 1),
             (ref.ALU_SLT, 0xFFFF_FFFF, 1, 1), (ref.ALU_SLTU, 0xFFFF_FFFF, 1, 0),
             (ref.ALU_SLL, 1, 0xFFFF_FFE1, 2), (ref.ALU_SUB, 0, 1, M32), (ref.ALU_ADD, M32, 1, 0)]
    for op, a, b, want in cases:
        got, _ = await apply(dut, op, a, b)
        assert got == want, f"op {op:#06b}: {a:#x},{b:#x} -> {got:#x}, want {want:#x}"
