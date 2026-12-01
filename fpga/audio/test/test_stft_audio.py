"""cocotb bench: the audio front end (rtl/board/stft_audio.v): the ring and its read pointer, the pair counter, the clip
counter, the on-chip tone path through the CIC (against the models), and the click marker on the PWM."""
import cocotb
import numpy as np
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer

import cic_model
import tone_model


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst_n.value = 0
    for s in ("s5_wr", "s6_wr", "s6_rd"):
        getattr(dut, s).value = 0
    dut.s5_addr.value = 0
    dut.s6_addr.value = 0
    dut.s5_wdata.value = 0
    dut.s6_wdata.value = 0
    dut.m_data.value = 0
    await ClockCycles(dut.clk, 4)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def w5(dut, word, v):
    await FallingEdge(dut.clk)
    dut.s5_addr.value, dut.s5_wdata.value, dut.s5_wr.value = word * 4, v, 1
    await FallingEdge(dut.clk)
    dut.s5_wr.value = 0


async def w6(dut, word, v):
    await FallingEdge(dut.clk)
    dut.s6_addr.value, dut.s6_wdata.value, dut.s6_wr.value = word * 4, v, 1
    await FallingEdge(dut.clk)
    dut.s6_wr.value = 0


async def r6(dut, word):
    """Combinational read in the cycle of rd, as the bridge does."""
    await FallingEdge(dut.clk)
    dut.s6_addr.value, dut.s6_rd.value = word * 4, 1
    await Timer(1, unit="ns")
    v = int(dut.s6_rdata.value)
    await FallingEdge(dut.clk)
    dut.s6_rd.value = 0
    return v


def s16(v):
    return v - 65536 if v & 0x8000 else v


@cocotb.test()
async def tone_through_ring(dut):
    """The tone source -> CIC -> ring: the samples read back from the ring equal the models' (NCO, sigma-delta, CIC) exactly."""
    await reset(dut)
    ftw = tone_model.ftw_for(1500.0)
    await w5(dut, 2, ftw)
    await w5(dut, 1, 1)             # tone on, amplitude 0.5
    await w5(dut, 0, 1)             # mic (clock and strobes) on
    # after the 400-clock wake, strobes every 20 clocks; 64 strobes per sample = 1280 clocks per sample
    await ClockCycles(dut.clk, 400 + 1280 * 40 + 100)
    pairs = await r6(dut, 2)
    assert pairs >= 18, pairs
    # the CIC takes the source's bit from before the strobe's update: one bit late (the reset value, 1, first)
    model = cic_model.cic_decimate([1] + tone_model.tone_bits(ftw, 64 * 60, 0))
    await w6(dut, 0, 0)
    got = []
    for i in range(16):
        w = await r6(dut, 1)        # DATA: the pointer then moves on
        got += [s16(w & 0xFFFF), s16(w >> 16)]
    assert (await r6(dut, 0)) == 16
    assert got == model[:32], (got[:6], model[:6])


@cocotb.test()
async def clip_counter(dut):
    """A full-scale tone (the model's CIC saturates) counts clipped samples; a write clears the counter."""
    await reset(dut)
    # 0 dB: feed the PDM pin an all-ones stream: the CIC output goes to +32767
    dut.m_data.value = 1
    await w5(dut, 0, 1)
    await ClockCycles(dut.clk, 400 + 1280 * 12)
    c = await r6(dut, 3)
    assert c >= 6, c
    await w6(dut, 3, 0)
    assert (await r6(dut, 3)) <= 1


@cocotb.test()
async def click_marker_on_pwm(dut):
    """With the marker on, a sample over the threshold starts a burst on the PWM: the pin is driven low some of the time
    (the amplifier on, level not at the middle); with the marker off the same input leaves the PWM at its middle."""
    await reset(dut)
    await w5(dut, 3, 64)            # gain at the cap
    await w5(dut, 4, 4000)          # threshold
    await w5(dut, 0, 3)             # mic on, amplifier on
    dut.m_data.value = 1            # a constant "loud" input: samples pegged at full scale
    async def low_fraction(n):
        low = 0
        for _ in range(n):
            await RisingEdge(dut.clk)
            low += int(dut.aud_pwm_low.value)
        return low / n
    off = await low_fraction(1280 * 8)
    await w5(dut, 1, 0x20)          # marker on
    on = await low_fraction(1280 * 8)
    assert abs(off - 0.5) < 0.1, off
    assert dut.aud_sd.value == 1
    # the burst alternates between +-3/4 full scale: the duty swings, so it is not the idle 50 %
    assert on != off
