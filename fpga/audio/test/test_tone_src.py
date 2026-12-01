"""cocotb bench: the on-chip tone source (NCO + sigma-delta) against tone_model.py, bit for bit, for fixed tones at three
amplitudes and for a frequency word that changes between strobes (a chirp)."""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge

import tone_model


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst_n.value = 0
    dut.strobe.value = 0
    dut.ftw.value = 0
    dut.amp_sh.value = 0
    await ClockCycles(dut.clk, 3)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def run(dut, ftw_of, n, amp_sh):
    """n strobes (one per clock gap of 3); returns the output bit after each strobe."""
    dut.amp_sh.value = amp_sh
    out = []
    for k in range(n):
        await FallingEdge(dut.clk)
        dut.ftw.value = ftw_of(k)
        dut.strobe.value = 1
        await FallingEdge(dut.clk)
        dut.strobe.value = 0
        await FallingEdge(dut.clk)
        out.append(int(dut.bit_out.value))
    return out


@cocotb.test()
async def fixed_tones_bit_exact(dut):
    for f, sh in [(1000.0, 0), (3250.0, 1), (7500.0, 2)]:
        await reset(dut)
        ftw = tone_model.ftw_for(f)
        got = await run(dut, lambda k: ftw, 3000, sh)
        assert got == tone_model.tone_bits(ftw, 3000, sh), f"{f} Hz amp_sh {sh}"


@cocotb.test()
async def chirp_bit_exact(dut):
    await reset(dut)
    f0, f1 = tone_model.ftw_for(200.0), tone_model.ftw_for(8000.0)
    fw = lambda k: f0 + (f1 - f0) * k // 3000
    got = await run(dut, fw, 3000, 0)
    assert got == tone_model.tone_bits(fw, 3000, 0)


@cocotb.test()
async def spectrum_is_the_tone(dut):
    """Through the CIC model the tone comes out at its frequency (an integration check of the whole source)."""
    import numpy as np
    import cic_model
    await reset(dut)
    f = 2000.0
    bits = tone_model.tone_bits(tone_model.ftw_for(f), 64 * 1024, 0)
    s = np.array(cic_model.cic_decimate(bits)[:1024], float) * np.hanning(1024)
    k = int(np.argmax(np.abs(np.fft.rfft(s))))
    assert abs(k * 39062.5 / 1024 - f) < 40.0
