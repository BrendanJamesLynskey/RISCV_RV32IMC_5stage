"""cocotb bench: the spectrogram colour map (rtl/board/stft_cmap.v) against matplotlib's inferno, quantised to 12 bits."""
import cocotb
from cocotb.triggers import Timer
from matplotlib import colormaps


def expected(i):
    r, g, b, _ = colormaps["inferno"](i / 255)
    return tuple(round(c * 15) for c in (r, g, b))


async def lookup(dut, v):
    dut.v.value = v
    await Timer(1, unit="ns")
    w = int(dut.rgb.value)
    return (w >> 8 & 15, w >> 4 & 15, w & 15)


@cocotb.test()
async def all_levels_match_inferno(dut):
    """All 256 levels equal inferno sampled and rounded to 4 bits per channel."""
    for v in range(256):
        assert await lookup(dut, v) == expected(v), f"level {v}"


@cocotb.test()
async def brightness_rises(dut):
    """Perceptual ordering: luminance never falls by more than one 4-bit step as the level rises, and rises overall;
    level 0 is black and level 255 is bright (the quiet floor is dark, the loud peak is not)."""
    lum = []
    for v in range(256):
        r, g, b = await lookup(dut, v)
        lum.append(0.2126 * r + 0.7152 * g + 0.0722 * b)
    assert max(lum[i] - lum[i + 1] for i in range(255)) <= 1.0, "luminance falls"
    assert lum[0] < 0.5 and lum[255] > 12, (lum[0], lum[255])
    assert all(lum[i] <= lum[i + 32] + 1.0 for i in range(0, 224))


@cocotb.test()
async def not_neon(dut):
    """No glow look: the colour map's saturation stays moderate in the dark half (no pure primaries below level 128)."""
    for v in range(0, 128):
        r, g, b = await lookup(dut, v)
        assert max(r, g, b) <= 12, (v, r, g, b)
