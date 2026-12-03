"""RV32C expander bench: all 49152 non-32-bit encodings (the whole 16-bit space with bits[1:0] != 3) against the model,
which is built from the RV32C tables. Plus pass-through of 32-bit words and the reserved-encoding census."""
import cocotb
from cocotb.triggers import Timer
from hypothesis import strategies as st

import refmodels as ref
from bench_util import Cover, draw

import os


async def expand(dut, w):
    dut.instr_in.value = w
    await Timer(1, "ns")
    return int(dut.instr_out.value), int(dut.is_compressed.value), int(dut.illegal_c.value)


@cocotb.test()
async def exhaustive_16bit(dut):
    cov = Cover("rvc")
    names = ["c.addi4spn", "c.lw", "c.sw", "c.addi", "c.jal", "c.li", "c.addi16sp", "c.lui", "c.srli", "c.srai", "c.andi",
             "c.sub", "c.xor", "c.or", "c.and", "c.j", "c.beqz", "c.bnez", "c.slli", "c.lwsp", "c.jr", "c.mv", "c.ebreak",
             "c.jalr", "c.add", "c.swsp",
             "c.lbu", "c.lhu", "c.lh", "c.sb", "c.sh", "c.zext.b", "c.sext.b", "c.zext.h", "c.sext.h", "c.not", "c.mul"]   # the last eleven: Zcb
    cov.declare("insn", names)
    cov.declare("flag", ["illegal_c", "reserved_trapped"])

    def name_of(c):
        q, f3, b12, rs2, rd = c & 3, (c >> 13) & 7, (c >> 12) & 1, (c >> 2) & 31, (c >> 7) & 31
        if q == 0:
            if f3 == 4:                                              # Zcb loads and stores
                sel, b6 = (c >> 10) & 7, (c >> 6) & 1
                return {0: "c.lbu", 1: "c.lh" if b6 else "c.lhu", 2: "c.sb", 3: None if b6 else "c.sh"}.get(sel)
            return {0: "c.addi4spn", 2: "c.lw", 6: "c.sw"}.get(f3)
        if q == 1:
            if f3 == 4:
                if (c >> 10) & 3 == 3 and b12:                       # Zcb: c.mul and the one-operand forms
                    return {2: "c.mul"}.get((c >> 5) & 3) if (c >> 5) & 3 != 3 else {0: "c.zext.b", 1: "c.sext.b", 2: "c.zext.h", 3: "c.sext.h", 5: "c.not"}.get((c >> 2) & 7)
                return ["c.srli", "c.srai", "c.andi", ["c.sub", "c.xor", "c.or", "c.and"][(c >> 5) & 3] if not b12 else None][(c >> 10) & 3]
            if f3 == 3: return "c.addi16sp" if rd == 2 else "c.lui"
            return {0: "c.addi", 1: "c.jal", 2: "c.li", 5: "c.j", 6: "c.beqz", 7: "c.bnez"}[f3]
        if f3 == 4:
            if not b12: return "c.jr" if rs2 == 0 else "c.mv"
            return ("c.ebreak" if rd == 0 else "c.jalr") if rs2 == 0 else "c.add"
        return {0: "c.slli", 2: "c.lwsp", 6: "c.swsp"}.get(f3)

    reserved = {}
    nmis = 0
    for c in range(1 << 16):
        if c & 3 == 3: continue
        got, is_c, ill = await expand(dut, 0xABCD_0000 | c)       # the upper half-word is the next instruction: it must not matter
        assert is_c == 1
        want, want_ill = ref.expand_c(c)
        r = ref.reserved_c(c)
        if r:                                                     # reserved / NSE: must trap (bug 4, fixed)
            assert ill == 1, f"c={c:#06x} ({r}): reserved encoding expanded to {got:#010x} without illegal_c"
            reserved[r] = reserved.get(r, 0) + 1
            cov.hit("flag", "reserved_trapped")
            continue
        if want_ill:
            assert ill == 1, f"c={c:#06x}: the model says illegal, the RTL expands to {got:#010x}"
            cov.hit("flag", "illegal_c")
            continue
        assert not ill, f"c={c:#06x}: illegal_c set on a legal encoding"
        assert got == want, f"c={c:#06x} ({name_of(c)}): expanded to {got:#010x}, want {want:#010x}"
        n = name_of(c)
        if n: cov.hit("insn", n)
    dut._log.info(f"reserved encodings trapped (illegal_c): {sum(reserved.values())} {reserved}")
    d = os.environ.get("UNIT_COV_DIR")
    if d:
        os.makedirs(d, exist_ok=True)
        import json
        with open(os.path.join(d, "rvc_reserved.json"), "w") as fh:
            json.dump(reserved, fh, indent=1)
    cov.close()


@cocotb.test()
async def pass_through_32bit(dut):
    """A word whose low bits are 11 is not compressed: it passes through unchanged and is_compressed is 0."""
    for x in draw(st.integers(0, (1 << 32) - 1).map(lambda v: v | 3), 2000, seed=3):
        got, is_c, ill = await expand(dut, x)
        assert (got, is_c, ill) == (x, 0, 0)
