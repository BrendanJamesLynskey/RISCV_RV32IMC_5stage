"""Divider bench (rtl/core/muldiv.v). The multiplies run in the core's MEM stage, not here (see doc)."""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer
from hypothesis import strategies as st

import refmodels as ref
from bench_util import Cover, EDGE32, M32, draw, u32

DIV_OPS = [ref.MD_DIV, ref.MD_DIVU, ref.MD_REM, ref.MD_REMU]
LATENCY = 33     # cycles from the start cycle to the cycle 'valid' is high (the header says 32 steps plus a done cycle)


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    dut.rst_n.value, dut.start.value, dut.hold.value, dut.kill.value = 0, 0, 0, 0
    dut.op.value, dut.a.value, dut.b.value = 0, 0, 0
    await ClockCycles(dut.clk, 3)
    dut.rst_n.value = 1
    await FallingEdge(dut.clk)


async def divide(dut, op, a, b, hold_cycles=0, junk=True):
    """Start a division; return (result, cycles from start to valid, busy trace). Operands change after the start cycle."""
    dut.op.value, dut.a.value, dut.b.value, dut.start.value = op, a, b, 1
    await Timer(1, "ns")
    busy_first = int(dut.busy.value)
    await FallingEdge(dut.clk)           # start was sampled at the rising edge in between
    dut.start.value = 0
    if junk: dut.a.value, dut.b.value, dut.op.value = a ^ 0xDEAD_BEEF, b ^ 0x1234_5678, ref.MD_DIV
    n = 1
    while not int(dut.valid.value):
        assert int(dut.busy.value), f"busy dropped before valid at cycle {n}"
        await FallingEdge(dut.clk)
        n += 1
        assert n < 80, "division never finished"
    assert not int(dut.busy.value), "busy must be low in the cycle valid is high"
    res = int(dut.result.value)
    if hold_cycles:
        dut.hold.value = 1
        for _ in range(hold_cycles):
            await FallingEdge(dut.clk)
            assert int(dut.valid.value) and int(dut.result.value) == res, "result not held while 'hold'"
        dut.hold.value = 0
    await FallingEdge(dut.clk)
    assert not int(dut.valid.value), "valid must drop after the result is taken"
    return res, n, busy_first


@cocotb.test()
async def div_random(dut):
    await reset(dut)
    cov = Cover("muldiv")
    cov.declare("op", DIV_OPS)
    cov.declare("case", ["div_by_zero", "overflow", "neg_a", "neg_b", "both_neg", "a_lt_b", "a_eq_b", "zero_a", "held"])
    vecs = draw(st.tuples(st.sampled_from(DIV_OPS), u32(), u32()), 300, seed=21)
    vecs += [(op, 0x8000_0000, M32) for op in DIV_OPS] + [(op, a, 0) for op in DIV_OPS for a in (0, 1, 0x8000_0000, M32)]
    for i, (op, a, b) in enumerate(vecs):
        hold = 2 if i % 7 == 0 else 0
        res, n, busy0 = await divide(dut, op, a, b, hold_cycles=hold)
        exp = ref.muldiv(op, a, b)
        assert res == exp, f"op={op} a={a:#010x} b={b:#010x}: got {res:#x}, want {exp:#x}"
        assert n == LATENCY, f"latency {n}, documented {LATENCY}"
        assert busy0 == 1, "busy must be high in the start cycle (the instruction stays in EX)"
        cov.hit("op", op)
        sa, sb = ref.sgn(a), ref.sgn(b)
        for name, cond in (("div_by_zero", b == 0), ("overflow", a == 0x8000_0000 and b == M32 and op in (ref.MD_DIV, ref.MD_REM)),
                           ("neg_a", op in (ref.MD_DIV, ref.MD_REM) and sa < 0), ("neg_b", op in (ref.MD_DIV, ref.MD_REM) and sb < 0),
                           ("both_neg", op in (ref.MD_DIV, ref.MD_REM) and sa < 0 and sb < 0), ("a_lt_b", a < b),
                           ("a_eq_b", a == b), ("zero_a", a == 0), ("held", hold > 0)):
            if cond: cov.hit("case", name)
    cov.close()


@cocotb.test()
async def div_kill_and_restart(dut):
    """A flushed division is abandoned (busy and valid drop); the next one is unaffected."""
    await reset(dut)
    for kill_at in (1, 5, 20, 31):
        dut.op.value, dut.a.value, dut.b.value, dut.start.value = ref.MD_DIVU, 1000, 7, 1
        await FallingEdge(dut.clk)
        dut.start.value = 0
        for _ in range(kill_at): await FallingEdge(dut.clk)
        dut.kill.value = 1
        await FallingEdge(dut.clk)
        dut.kill.value = 0
        await Timer(1, "ns")
        assert not int(dut.busy.value) and not int(dut.valid.value), f"kill at {kill_at}: still busy/valid"
        for _ in range(40):
            await FallingEdge(dut.clk)
            assert not int(dut.valid.value), "a killed division must never deliver a result"
    res, n, _ = await divide(dut, ref.MD_REMU, 1000, 7)
    assert res == 1000 % 7


@cocotb.test()
async def non_div_ops_are_ignored(dut):
    """A multiply op on 'start' does not start a division: no busy, no valid."""
    await reset(dut)
    for op in (ref.MD_MUL, ref.MD_MULH, ref.MD_MULHSU, ref.MD_MULHU):
        dut.op.value, dut.a.value, dut.b.value, dut.start.value = op, 12345, 678, 1
        await Timer(1, "ns")
        assert not int(dut.busy.value), f"op {op} raised busy"
        await FallingEdge(dut.clk)
        dut.start.value = 0
        for _ in range(5):
            await FallingEdge(dut.clk)
            assert not int(dut.busy.value) and not int(dut.valid.value)
