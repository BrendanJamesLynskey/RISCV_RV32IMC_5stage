"""cocotb bench: the audio path against the Python model (bit-exact), the gain cap,
the open-drain PWM rules, the FIFO, and an end-to-end synthetic-tone run."""
import cocotb
import numpy as np
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge

import cic_model

DATA, STATUS, GAIN, CTRL = 0, 1, 2, 3


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst_n.value = 0
    dut.wr.value = 0
    dut.rd.value = 0
    dut.addr.value = 0
    dut.wdata.value = 0
    dut.m_data.value = 0
    await ClockCycles(dut.clk, 4)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def bus_write(dut, addr, val):
    await FallingEdge(dut.clk)
    dut.addr.value, dut.wdata.value, dut.wr.value = addr, val, 1
    await FallingEdge(dut.clk)
    dut.wr.value = 0


async def bus_read(dut, addr):
    await FallingEdge(dut.clk)
    dut.addr.value, dut.rd.value = addr, 1
    await FallingEdge(dut.clk)
    dut.rd.value = 0
    return int(dut.rdata.value)


def s32(v, bits=16):
    return v - (1 << bits) if v >> (bits - 1) else v


async def pdm_source(dut, bits):
    """New bit on every falling edge of m_clk: the mic drives DATA, the FPGA samples at the rising edge."""
    k = 0
    while True:
        await FallingEdge(dut.m_clk)
        dut.m_data.value = bits[k % len(bits)]
        k += 1


async def capture(dut, got_bits, got_out):
    while True:
        await RisingEdge(dut.clk)
        if dut.u_mic.pdm_valid.value == 1:
            got_bits.append(int(dut.u_mic.pdm_bit.value))
        if dut.dbg_valid.value == 1:
            got_out.append(s32(int(dut.dbg_sample.value) & 0xFFFF))


@cocotb.test()
async def reset_state(dut):
    """After reset: mic off, amp off (AUD_SD low), pin released, gain -24 dBFS, m_lrsel low."""
    await reset(dut)
    assert dut.aud_sd.value == 0
    assert dut.aud_pwm_low.value == 0
    assert dut.m_clk.value == 0
    assert dut.m_lrsel.value == 0
    assert await bus_read(dut, GAIN) == 16
    assert await bus_read(dut, CTRL) == 0


@cocotb.test()
async def gain_cap(dut):
    """The gain register cannot be written above -12 dBFS (64/256)."""
    await reset(dut)
    for w, expect in [(10, 10), (64, 64), (65, 64), (255, 64), (0x100, 64), (0xFFFFFFFF, 64), (0, 0), (16, 16)]:
        await bus_write(dut, GAIN, w)
        assert await bus_read(dut, GAIN) == expect, f"wrote {w:#x}"
    # the cap in dBFS
    import math
    assert abs(20 * math.log10(64 / 256) - (-12.04)) < 0.01
    assert abs(20 * math.log10(16 / 256) - (-24.08)) < 0.01


@cocotb.test()
async def pwm_open_drain(dut):
    """The pin is only ever pulled low or released; duty follows the sample; released when off."""
    await reset(dut)
    await bus_write(dut, GAIN, 255)            # clamps to 64
    for sample, expect_duty in [(0, 512), (0x7FFF, 1022), (-32768, 1), (0x2000, 512 + (((0x2000 * 64) >> 8) >> 4))]:
        await bus_write(dut, CTRL, 2)          # amp on
        await bus_write(dut, DATA, sample & 0xFFFF)
        await ClockCycles(dut.clk, 2100)       # two PWM periods: the new duty is loaded
        rel = 0
        for _ in range(1024):
            await RisingEdge(dut.clk)
            rel += 1 if dut.aud_pwm_low.value == 0 else 0
        assert abs(rel - expect_duty) <= 2, f"sample {sample}: released {rel} of 1024, expected {expect_duty}"
        assert dut.aud_sd.value == 1
    await bus_write(dut, CTRL, 0)
    await ClockCycles(dut.clk, 4)
    assert dut.aud_sd.value == 0
    for _ in range(1100):
        await RisingEdge(dut.clk)
        assert dut.aud_pwm_low.value == 0      # amp off: released


@cocotb.test()
async def fifo_overflow_order(dut):
    """Fill past 16: oldest kept in order, overflow set, then cleared by a write."""
    await reset(dut)
    bits = [1, 0] * 64
    cocotb.start_soon(pdm_source(dut, bits))
    got_bits, got_out = [], []
    cocotb.start_soon(capture(dut, got_bits, got_out))
    await bus_write(dut, CTRL, 1)
    while len(got_out) < 20:
        await ClockCycles(dut.clk, 1000)
    st = await bus_read(dut, STATUS)
    assert st & 0x1F == 16 and st & 0x100 and not st & 0x200, hex(st)
    popped = [s32(await bus_read(dut, DATA), 32) for _ in range(16)]
    assert popped == got_out[:16]
    st = await bus_read(dut, STATUS)
    await bus_write(dut, STATUS, 0x100)
    st = await bus_read(dut, STATUS)
    assert not st & 0x100
    # empty read returns 0 (drain whatever arrived meanwhile)
    await bus_write(dut, CTRL, 0)
    await ClockCycles(dut.clk, 200)
    for _ in range(20):
        await bus_read(dut, DATA)
    assert await bus_read(dut, DATA) == 0
    assert (await bus_read(dut, STATUS)) & 0x200


@cocotb.test()
async def wake_and_clock(dut):
    """m_clk is 2.5 MHz, 50 % duty; no samples until the wake time has passed."""
    await reset(dut)
    await bus_write(dut, CTRL, 1)
    strobes = []
    for cyc in range(900):
        await RisingEdge(dut.clk)
        strobes.append(1 if dut.u_mic.pdm_valid.value == 1 else 0)
    first = strobes.index(1)
    assert 380 <= first <= 440, f"first sample after {first} clocks, wake is 400"
    strobes = strobes[first:]
    idx = [i for i, v in enumerate(strobes) if v]
    assert len(idx) >= 8
    assert all(b - a == 40 for a, b in zip(idx, idx[1:])), idx


@cocotb.test()
async def tone_end_to_end(dut):
    """A sigma-delta 1 kHz tone through the RTL: bit-exact against the model, peak at 1 kHz,
    and the same samples come out of the FIFO when software reads it."""
    await reset(dut)
    bits = cic_model.tone_bits(1000.0, 0.5, 64 * 300)
    cocotb.start_soon(pdm_source(dut, bits))
    got_bits, got_out, fifo = [], [], []
    cocotb.start_soon(capture(dut, got_bits, got_out))
    await bus_write(dut, CTRL, 1)
    popped = 0
    while popped < 260:
        await ClockCycles(dut.clk, 200)
        while (await bus_read(dut, STATUS)) & 0x1F:
            fifo.append(s32(await bus_read(dut, DATA), 32))
            popped += 1
    await bus_write(dut, CTRL, 0)
    # the sampled bits are a contiguous run of the stream the source drove
    n = len(got_bits)
    assert n >= 64 * 260
    doubled = bits + bits
    assert any(doubled[j:j + n] == got_bits for j in range(0, 40)), "sampled bits are not the stream the source drove"
    model = cic_model.cic_decimate(got_bits)
    assert got_out[:len(model)] == model[:len(got_out)], "RTL differs from the model"
    assert fifo == got_out[:len(fifo)], "FIFO differs from the decimator output"
    # spectrum: skip the CIC's start-up
    x = np.array(got_out[8:8 + 256], dtype=float)
    fs = 2.5e6 / 64
    spec = np.abs(np.fft.rfft(x * np.hanning(len(x))))
    peak = int(np.argmax(spec))
    f_peak = peak * fs / len(x)
    assert abs(f_peak - 1000.0) < 2 * fs / len(x), f_peak
    sig = (spec[peak - 2:peak + 3] ** 2).sum()
    noise = (spec[1:] ** 2).sum() - sig
    snr = 10 * np.log10(sig / noise)
    dut._log.info(f"1 kHz tone: peak at {f_peak:.1f} Hz, SNR {snr:.1f} dB, {len(model)} samples")
    assert snr > 30
    amp = np.abs(x).max()
    assert 0.4 * 32768 < amp < 0.6 * 32768, amp
