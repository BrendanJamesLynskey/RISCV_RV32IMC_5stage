"""cocotb bench: the waterfall column buffer, the text RAM and the USB stream (rtl/board/stft_wf.v, STREAM_DIV = 7)."""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer

import stft_frames as SF

BIT = 8          # clocks per stream bit (STREAM_DIV + 1)


def pat(f, b):
    return (f * 3 + b) & 255


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    cocotb.start_soon(Clock(dut.pclk, 13.468, unit="ns").start())
    dut.rst_n.value = 0
    dut.s7_wr.value = 0
    dut.s7_addr.value = 0
    dut.s7_wdata.value = 0
    dut.wf_raddr.value = 0
    dut.txt_raddr.value = 0
    await ClockCycles(dut.clk, 4)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def wr(dut, word, val):
    await FallingEdge(dut.clk)
    dut.s7_addr.value, dut.s7_wdata.value, dut.s7_wr.value = word * 4, val, 1
    await FallingEdge(dut.clk)
    dut.s7_wr.value = 0


async def status(dut):
    dut.s7_addr.value = 36 * 4
    await Timer(1, unit="ns")
    v = int(dut.s7_rdata.value)
    return dict(copying=v & 1, streaming=v >> 1 & 1, drops=v >> 8 & 255, frames=v >> 16)


async def fill(dut, f):
    for w in range(32):
        v = sum(pat(f, 4 * w + i) << (8 * i) for i in range(4))
        await wr(dut, w, v)


async def commit(dut, f, stream=False):
    await fill(dut, f)
    await wr(dut, 32, 3 if stream else 1)


async def wait_idle(dut):
    for _ in range(200000):
        s = await status(dut)
        if not s["copying"] and not s["streaming"]:
            await ClockCycles(dut.clk, 3)       # the Gray pointer register follows the pointer by one clock
            return
        await RisingEdge(dut.clk)
    raise AssertionError("still busy")


async def wait_copy_done(dut):
    """The frame buffer must not be written, nor a commit issued, while a copy is running (128 clocks): the firmware
    commits once per 3 ms; the bench waits."""
    for _ in range(1000):
        if not (await status(dut))["copying"]:
            return
        await RisingEdge(dut.clk)
    raise AssertionError("copy never finished")


async def read_px(dut, col, b):
    await FallingEdge(dut.pclk)
    dut.wf_raddr.value = (col << 7) | b
    await FallingEdge(dut.pclk)
    await FallingEdge(dut.pclk)
    return int(dut.wf_rdata.value)


def gray_to_bin(g):
    b = 0
    while g:
        b ^= g
        g >>= 1
    return b


@cocotb.test()
async def column_copy_and_scroll(dut):
    """600 commits wrap the 512-column RAM: the pointer is 88, the oldest column on screen is frame 88, the newest 599."""
    await reset(dut)
    await commit(dut, 0)
    await wait_idle(dut)
    assert (await status(dut))["frames"] == 1
    for b in (0, 1, 63, 127):
        assert await read_px(dut, 0, b) == pat(0, b), b
    assert gray_to_bin(int(dut.wptr_gray.value)) == 1
    for f in range(1, 600):
        await commit(dut, f)
        await wait_idle(dut)
    assert (await status(dut))["frames"] == 600
    wp = gray_to_bin(int(dut.wptr_gray.value))
    assert wp == 600 % 512, wp
    for x, frame in ((0, 88), (1, 89), (255, 343), (511, 599)):
        for b in (0, 5, 127):
            assert await read_px(dut, (wp + x) % 512, b) == pat(frame, b), (x, b)


@cocotb.test()
async def gray_pointer_changes_one_bit(dut):
    """Across the clock-domain crossing only one bit of the pointer changes per step (no torn reads)."""
    await reset(dut)
    last = int(dut.wptr_gray.value)
    for f in range(20):
        await commit(dut, f)
        await wait_idle(dut)
        g = int(dut.wptr_gray.value)
        assert bin(g ^ last).count("1") == 1
        last = g


@cocotb.test()
async def text_ram(dut):
    await reset(dut)
    await wr(dut, 37, 5)
    await wr(dut, 38, 0x44434241)
    await wr(dut, 38, 0x48474645)
    for addr, want in ((5, 0x44434241), (6, 0x48474645)):
        await FallingEdge(dut.pclk)
        dut.txt_raddr.value = addr
        await FallingEdge(dut.pclk)
        await FallingEdge(dut.pclk)
        assert int(dut.txt_rdata.value) == want


async def uart_capture(dut, out):
    while True:
        await FallingEdge(dut.stream_tx)
        await ClockCycles(dut.clk, BIT + BIT // 2)
        b = 0
        for i in range(8):
            b |= int(dut.stream_tx.value) << i
            await ClockCycles(dut.clk, BIT)
        out.append(b)


@cocotb.test()
async def usb_stream_frame(dut):
    """A commit with the stream bit sends A5 5A, the header, the column and a checksum; a commit during the frame
    does not disturb it; a second stream request while busy is counted as a drop."""
    await reset(dut)
    got = []
    cocotb.start_soon(uart_capture(dut, got))
    await wr(dut, 33, 0x04D2_0301)      # hz 1234, flags 3, seq 1
    await wr(dut, 34, 0x32_00C0DE)      # load 50 %, cycles 0x00C0DE
    await wr(dut, 35, 0x0D_80_0007)     # peak bin 13, nbins 128, clip 7
    await commit(dut, 7, stream=True)
    await wait_copy_done(dut)
    await ClockCycles(dut.clk, 300)
    assert (await status(dut))["streaming"] == 1
    await commit(dut, 8)                # not streamed: must not change the frame in flight
    await wait_copy_done(dut)
    await commit(dut, 9, stream=True)   # busy: dropped
    await ClockCycles(dut.clk, 143 * 10 * BIT + 2000)
    s = await status(dut)
    assert s["drops"] == 1 and s["frames"] == 3, s
    frames = list(SF.frames(bytes(got)))
    assert len(frames) == 1 and len(got) == 143, (len(frames), len(got))
    h, d = frames[0]
    assert (h["seq"], h["flags"], h["peak_hz"], h["cycles"], h["load_pct"], h["clip"], h["nbins"], h["peak_bin"]) == \
           (1, 3, 1234, 0xC0DE, 0x32, 7, 128, 13), h
    assert d == [pat(7, b) for b in range(128)]
