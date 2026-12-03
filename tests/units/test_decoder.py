"""Decoder bench: the control bundle, immediate and register fields of every base-ISA format against the model;
the scalar-crypto routing; the extension opcodes against the documented encoding tables; and the property that
an illegal word has no side effect."""
import random

import cocotb
from cocotb.triggers import Timer
from hypothesis import strategies as st

import ext_encodings as ext
import refmodels as ref
from bench_util import Cover, M32, draw

BASE_OPS = [ref.OP_LUI, ref.OP_AUIPC, ref.OP_JAL, ref.OP_JALR, ref.OP_BRANCH, ref.OP_LOAD, ref.OP_STORE,
            ref.OP_IMM, ref.OP_REG, ref.OP_FENCE, ref.OP_SYSTEM, ref.OP_AMO]


async def dec(dut, x):
    dut.instr.value = x
    await Timer(1, "ns")
    return int(dut.ctrl.value), int(dut.imm.value), int(dut.rs1_addr.value), int(dut.rs2_addr.value), int(dut.rd_addr.value)


def word(op):
    """A Hypothesis strategy for words with major opcode `op`, with the funct fields drawn from the values that matter."""
    f7 = st.sampled_from([0, 1, 0x20, 0x30, 0x04, 0x05, 0x07, 0x10, 0x14, 0x24, 0x28, 0x2A, 0x34, 0x7F]) | st.integers(0, 127)
    return st.builds(lambda hi, f3, lo, rd, rs1: ((hi << 25) | (lo << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op),
                     f7, st.integers(0, 7), st.integers(0, 31), st.integers(0, 31), st.integers(0, 31))


def check_base(x, got, d):
    c, imm, rs1, rs2, rd = got
    exp = ref.decode(x)
    f = ref.ctrl_fields(c)
    assert f == exp, f"instr {x:#010x}: decode differs: " + ", ".join(f"{k} got {f[k]:#x} want {exp[k]:#x}" for k in exp if f[k] != exp[k])
    assert imm == ref.imm_of(x), f"instr {x:#010x}: imm {imm:#x}, want {ref.imm_of(x):#x}"
    assert (rs1, rs2, rd) == ((x >> 15) & 31, (x >> 20) & 31, (x >> 7) & 31)


@cocotb.test()
async def base_formats(dut):
    cov = Cover("decoder")
    cov.declare("opcode", BASE_OPS)
    cov.declare("branch_f3", range(8))
    cov.declare("system", ["ecall", "ebreak", "mret", "illegal_f3_0", "csrrw", "csrrs", "csrrc", "csrrwi", "csrrsi", "csrrci", "seed_read_only", "wfi", "csr_unimplemented", "csr_readonly_write", "csr_readonly_read"])
    cov.declare("m_ext", range(8))
    cov.declare("imm_sign", ["neg", "pos"])
    cov.declare("zk", ["reg", "imm"])
    cov.declare("amo", ["lr", "sc"] + ["amo_f5_%02x" % f for f in ref.AMO_F5 if f not in (2, 3)] + ["aqrl", "bad_f3", "bad_f5", "lr_rs2"])
    cov.declare("ext_rule", [r[0] for r in ext.RULES])
    cov.declare("ext_illegal", ["custom0", "custom1", "reserved_opcode", "near_miss"])
    rnd = random.Random(31)
    vecs = []
    for i, op in enumerate(BASE_OPS):
        vecs += draw(word(op), 400, seed=100 + i)
    # the scalar-crypto and CSR/seed corner encodings, by construction
    for f7, f3 in sorted(ref.ZK_REG): vecs.append((f7 << 25) | (3 << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | ref.OP_REG)
    for i12, f3 in sorted(ref.ZK_IMM_12): vecs.append((i12 << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | ref.OP_IMM)
    # the B extension's shift-amount forms (bclri, binvi, bseti, bexti), with shift amounts 0..31, and the near misses:
    # the unary group (clz ... sext.h) with each of the 32 values of its rs2 field, and the OP funct7 values it shares with them
    for f7, f3 in sorted(ref.ZB_IMM_F7 | {(0x30, 5)}):   # and rori, the shift-amount form Zbb shares with Zbkb
        for sh in (0, 1, 15, 31): vecs.append((f7 << 25) | (sh << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | ref.OP_IMM)
    for n in range(32):
        vecs.append((0x30 << 25) | (n << 20) | (4 << 15) | (1 << 12) | (5 << 7) | ref.OP_IMM)
        vecs.append((0x14 << 25) | (n << 20) | (4 << 15) | (5 << 12) | (5 << 7) | ref.OP_IMM)
    for f7 in (0x10, 0x05, 0x24, 0x34, 0x14, 0x07):   # the B extension's OP funct7 values, and Zicond's (czero.eqz, czero.nez)
        for f3 in range(8): vecs.append((f7 << 25) | (3 << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | ref.OP_REG)
    for f3 in range(8): vecs.append((1 << 25) | (3 << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | ref.OP_REG)   # the M extension
    # the A extension: every funct5 with every aq/rl pair, and the near misses (funct3, funct5, LR with rs2 != 0)
    for f5 in range(32):
        for aqrl in range(4):
            for f3 in (2, 3, 0):
                vecs.append((f5 << 27) | (aqrl << 25) | (3 << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | ref.OP_AMO)
                if f5 == 2: vecs.append((f5 << 27) | (aqrl << 25) | (0 << 20) | (4 << 15) | (f3 << 12) | (5 << 7) | ref.OP_AMO)
    for f3 in range(1, 8):
        for rs1 in (0, 1):
            vecs.append((0x015 << 20) | (rs1 << 15) | (f3 << 12) | (5 << 7) | ref.OP_SYSTEM)
    for e in (0, 1, 0x302, 0x105, 0x002, 0x300):
        vecs.append((e << 20) | ref.OP_SYSTEM)
    vecs += [(0x105 << 20) | (rs1 << 15) | (rd << 7) | ref.OP_SYSTEM for rs1, rd in ((1, 0), (0, 1))]   # WFI needs rd = rs1 = 0
    # every CSR address against every CSR funct3 with rs1 (zimm) zero and non-zero: implemented, unimplemented, read-only
    for a in range(0x1000):
        for f3 in range(1, 8):
            vecs.append((a << 20) | (0 << 15) | (f3 << 12) | (5 << 7) | ref.OP_SYSTEM)
            if a in ref.IMPLEMENTED_CSRS or a & 0xFF == 0x00 or a >> 10 == 3 and a & 0xFF < 0x20:
                vecs.append((a << 20) | (7 << 15) | (f3 << 12) | (5 << 7) | ref.OP_SYSTEM)
    for x in vecs:
        got = await dec(dut, x)
        check_base(x, got, None)
        op, f3 = x & 0x7F, (x >> 12) & 7
        cov.hit("opcode", op)
        if op == ref.OP_BRANCH: cov.hit("branch_f3", f3)
        if op == ref.OP_REG and (x >> 25) == 1: cov.hit("m_ext", f3)
        if op in (ref.OP_LOAD, ref.OP_IMM): cov.hit("imm_sign", "neg" if x >> 31 else "pos")
        if ref.is_zk(x): cov.hit("zk", "reg" if op == ref.OP_REG else "imm")
        if op == ref.OP_AMO:
            f5 = x >> 27
            if f3 != 2: cov.hit("amo", "bad_f3")
            elif f5 not in ref.AMO_F5: cov.hit("amo", "bad_f5")
            elif f5 == 2 and (x >> 20) & 31: cov.hit("amo", "lr_rs2")
            else:
                cov.hit("amo", {2: "lr", 3: "sc"}.get(f5, "amo_f5_%02x" % f5))
                if (x >> 25) & 3: cov.hit("amo", "aqrl")
        if op == ref.OP_SYSTEM:
            e = x >> 20
            if f3 == 0:
                cov.hit("system", {0: "ecall", 1: "ebreak", 0x302: "mret", 0x105: "wfi"}.get(e, "illegal_f3_0") if e != 0x105 or (x >> 7) & 0x1FFF == 0 else "illegal_f3_0")
            elif f3 != 4:
                if e not in ref.IMPLEMENTED_CSRS: cov.hit("system", "csr_unimplemented")
                elif e >> 10 == 3: cov.hit("system", "csr_readonly_write" if ((f3 & 3) == 1 or (x >> 15) & 31) else "csr_readonly_read")
                cov.hit("system", ["", "csrrw", "csrrs", "csrrc", "", "csrrwi", "csrrsi", "csrrci"][f3])
                if e == 0x015 and f3 & 2 and (x >> 15) & 31 == 0: cov.hit("system", "seed_read_only")
    # extension encodings: every documented rule accepts (and writes rd or not, as the table says) ...
    for rule in ext.RULES:
        for _ in range(40):
            x = ext.sample(rule, rnd)
            c, imm, *_ = await dec(dut, x)
            f = ref.ctrl_fields(c)
            assert not f["illegal"], f"{rule[0]}: {x:#010x} rejected as illegal"
            assert f["reg_wr"] == int(rule[3]), f"{rule[0]}: {x:#010x} reg_wr {f['reg_wr']}, table says {int(rule[3])}"
            cov.hit("ext_rule", rule[0])
    # ... and a near miss of each rule (one fixed field broken) is illegal unless another rule accepts it
    for rule in ext.RULES:
        for field, lo, width in (("rd", 7, 5), ("rs1", 15, 5), ("rs2", 20, 5), ("f3", 12, 3), ("f7", 25, 7)):
            if field not in rule[2] and not (field == "f7" and "f7lo6" in rule[2]):
                continue
            for _ in range(12):
                x = ext.sample(rule, rnd)
                x ^= (rnd.randrange(1, 1 << width)) << lo
                c, *_ = await dec(dut, x)
                legal = ext.classify(x)
                assert bool(ref.ctrl_fields(c)["illegal"]) == (legal is None), \
                    f"near miss of {rule[0]} ({field} changed): {x:#010x}, tables say {legal}, illegal={ref.ctrl_fields(c)['illegal']}"
                cov.hit("ext_illegal", "near_miss")
    # ... and every other word in the two custom opcodes is illegal
    for opc, nm in ((ext.C0, "custom0"), (ext.C1, "custom1")):
        for x in draw(word(opc), 2500, seed=77) + [(rnd.getrandbits(25) << 7) | opc for _ in range(1500)]:
            c, *_ = await dec(dut, x)
            f = ref.ctrl_fields(c)
            legal = ext.classify(x)
            assert bool(f["illegal"]) == (legal is None), f"{x:#010x} ({nm}): illegal={f['illegal']}, tables say {legal}"
            if legal is None: cov.hit("ext_illegal", nm)
    for x in draw(st.integers(0, M32), 3000, seed=5):
        if x & 0x7F in BASE_OPS + [ext.C0, ext.C1]: continue
        c, *_ = await dec(dut, x)
        assert ref.ctrl_fields(c)["illegal"] == 1, f"unknown opcode {x & 0x7F:#x} must be illegal"
        cov.hit("ext_illegal", "reserved_opcode")
    cov.close()


@cocotb.test()
async def illegal_has_no_side_effects(dut):
    """Whatever the word, an instruction flagged illegal must not write a register, touch memory or CSRs, jump or branch:
    the pipeline takes the trap, and a side effect would be visible before it does."""
    for x in draw(st.integers(0, M32), 6000, seed=9) + draw(word(ref.OP_SYSTEM), 1500, seed=10) + draw(word(ref.OP_BRANCH), 800, seed=12):
        c, *_ = await dec(dut, x)
        f = ref.ctrl_fields(c)
        if f["illegal"]:
            for k in ("reg_wr", "mem_rd", "mem_wr", "csr_en", "jal", "jalr", "br_type", "ecall", "ebreak", "mret", "muldiv_en"):
                assert f[k] == 0, f"illegal word {x:#010x} has {k}={f[k]}"
