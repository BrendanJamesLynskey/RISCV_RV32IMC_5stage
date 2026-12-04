"""Reference models for the unit benches. Written from the RISC-V specification (unprivileged ISA,
privileged ISA for the CSRs), not from the RTL: where the RTL chooses (an undefined ALU op, a counter
write), the model says what the BRV32P documentation says and the bench notes it."""
from bench_util import M32, sgn

# ── ALU ──────────────────────────────────────────────────────────────────────────────────────────
ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU, ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND, ALU_PASS_B = \
    0b0000, 0b1000, 0b0001, 0b0010, 0b0011, 0b0100, 0b0101, 0b1101, 0b0110, 0b0111, 0b1111
ALU_OPS = [ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU, ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND, ALU_PASS_B]


def alu(op, a, b):
    sh = b & 31
    if op == ALU_ADD: r = a + b
    elif op == ALU_SUB: r = a - b
    elif op == ALU_SLL: r = a << sh
    elif op == ALU_SLT: r = int(sgn(a) < sgn(b))
    elif op == ALU_SLTU: r = int(a < b)
    elif op == ALU_XOR: r = a ^ b
    elif op == ALU_SRL: r = a >> sh
    elif op == ALU_SRA: r = sgn(a) >> sh
    elif op == ALU_OR: r = a | b
    elif op == ALU_AND: r = a & b
    elif op == ALU_PASS_B: r = b
    else: r = 0                       # an unused ALU op code gives 0 (the decoder never emits one)
    r &= M32
    return r, int(r == 0)


# ── M extension, as RISC-V Vol 1 chapter 13 defines it ───────────────────────────────────────────
MD_MUL, MD_MULH, MD_MULHSU, MD_MULHU, MD_DIV, MD_DIVU, MD_REM, MD_REMU = range(8)


def muldiv(op, a, b):
    if op == MD_MUL: return (a * b) & M32
    if op == MD_MULH: return ((sgn(a) * sgn(b)) >> 32) & M32
    if op == MD_MULHSU: return ((sgn(a) * b) >> 32) & M32
    if op == MD_MULHU: return ((a * b) >> 32) & M32
    if op in (MD_DIV, MD_REM):
        if b == 0: return M32 if op == MD_DIV else a
        if a == 0x8000_0000 and b == M32: return 0x8000_0000 if op == MD_DIV else 0   # overflow
        q = abs(sgn(a)) // abs(sgn(b))
        if (sgn(a) < 0) != (sgn(b) < 0): q = -q
        return q & M32 if op == MD_DIV else (sgn(a) - q * sgn(b)) & M32
    if b == 0: return M32 if op == MD_DIVU else a
    return a // b if op == MD_DIVU else a % b


# ── Hazard unit ──────────────────────────────────────────────────────────────────────────────────
FWD_NONE, FWD_EX_MEM, FWD_MEM_WB = 0, 1, 2


def hazard(i):
    """i: dict of the unit's inputs. Returns the dict of its outputs."""
    def use(rd):   # a producer in EX whose result is not ready for the consumer in ID
        return rd != 0 and (rd == i["id_rs1"] or rd == i["id_rs2"])

    def fwd(rs):
        if i["mem_reg_wr"] and i["mem_rd"] != 0 and i["mem_rd"] == rs: return FWD_EX_MEM
        if i["wb_reg_wr"] and i["wb_rd"] != 0 and i["wb_rd"] == rs: return FWD_MEM_WB
        return FWD_NONE

    o = dict(stall_if=0, stall_id=0, stall_ex=0, flush_id=0, flush_ex=0, flush_mem=0)
    if i["muldiv_busy"]:
        o.update(stall_if=1, stall_id=1, stall_ex=1)
    elif (i["ex_mem_rd"] and use(i["ex_rd"])) or (i["ex_mul"] and use(i["ex_rd"])) or \
         (i["ex_csr"] and use(i["ex_rd"])) or i["acc_use"]:     # acc_use: an acc.rd* behind an accumulator update
        o.update(stall_if=1, stall_id=1, flush_ex=1)
    o["stall_if_raw"] = o["stall_if"]
    if i["branch_mispredict"]:
        o.update(flush_id=1, flush_ex=1, stall_if=0, stall_id=0)
    if i["trap"]:
        o["flush_mem"] = 1
    o["fwd_rs1"] = fwd(i["ex_rs1"])
    o["fwd_rs2"] = fwd(i["ex_rs2"])
    return o


# The CSR addresses the core implements (privileged spec names; csr.v and decoder.v must agree with this list)
IMPLEMENTED_CSRS = ({0x015, 0x300, 0x301, 0x304, 0x305, 0x310, 0x320, 0x340, 0x341, 0x342, 0x343, 0x344, 0xB00, 0xB02, 0xB80, 0xB82,
                     0xC00, 0xC02, 0xC80, 0xC82, 0xF11, 0xF12, 0xF13, 0xF14, 0xF15}
                    | {0x320 + n for n in range(3, 17)} | {base + n for base in (0xB00, 0xB80, 0xC00, 0xC80) for n in range(3, 17)})
def csr_implemented(a): return a in IMPLEMENTED_CSRS


# ── Decoder (RV32I + M + Zicsr; the extension opcodes are checked by property) ───────────────────
(OP_LUI, OP_AUIPC, OP_JAL, OP_JALR, OP_BRANCH, OP_LOAD, OP_STORE, OP_IMM, OP_REG, OP_FENCE, OP_SYSTEM,
 OP_CUSTOM0, OP_CUSTOM1) = (0x37, 0x17, 0x6F, 0x67, 0x63, 0x03, 0x23, 0x13, 0x33, 0x0F, 0x73, 0x0B, 0x2B)
OP_AMO = 0x2F      # A extension
AMO_F5 = (0b00001, 0b00000, 0b00100, 0b01100, 0b01000, 0b10000, 0b10100, 0b11000, 0b11100, 0b00011, 0b00010)   # swap add xor and or min max minu maxu sc lr

# ctrl layout: field -> (msb, lsb)
CTRL = dict(alu_op=(43, 40), alu_src=(39, 39), muldiv_en=(38, 38), muldiv_op=(37, 35), mem_rd=(34, 34),
            mem_wr=(33, 33), mem_width=(32, 31), mem_sign=(30, 30), reg_wr=(29, 29), wb_sel=(28, 26),
            br_type=(25, 23), jal=(22, 22), jalr=(21, 21), csr_en=(20, 20), csr_op=(19, 17),
            csr_addr=(16, 5), ecall=(4, 4), ebreak=(3, 3), mret=(2, 2), fence=(1, 1), illegal=(0, 0))
WB_ALU, WB_MEM, WB_PC4, WB_CSR, WB_MULDIV, WB_AUIPC, WB_DSP, WB_AGU = range(8)


def ctrl_fields(c):
    return {k: (c >> lo) & ((1 << (hi - lo + 1)) - 1) for k, (hi, lo) in CTRL.items()}


def bits(x, hi, lo):
    return (x >> lo) & ((1 << (hi - lo + 1)) - 1)


def imm_of(x):
    op = x & 0x7F
    s = lambda v, n: v - (1 << n) if v >> (n - 1) else v   # sign-extend an n-bit value to a Python int
    if op in (OP_LOAD, OP_JALR, OP_IMM): v = s(bits(x, 31, 20), 12)
    elif op == OP_STORE: v = s((bits(x, 31, 25) << 5) | bits(x, 11, 7), 12)
    elif op == OP_BRANCH:
        v = s((bits(x, 31, 31) << 12) | (bits(x, 7, 7) << 11) | (bits(x, 30, 25) << 5) | (bits(x, 11, 8) << 1), 13)
    elif op in (OP_LUI, OP_AUIPC): v = s(bits(x, 31, 12) << 12, 32)
    elif op == OP_JAL:
        v = s((bits(x, 31, 31) << 20) | (bits(x, 19, 12) << 12) | (bits(x, 20, 20) << 11) | (bits(x, 30, 21) << 1), 21)
    elif op == OP_SYSTEM: v = bits(x, 19, 15) if bits(x, 14, 14) else 0
    else: v = 0
    return v & M32


# Scalar-crypto encodings the decoder routes to the extension unit (WB_DSP): (funct7, funct3) on OP_REG,
# from the Zbkb/Zbkc/Zbkx/Zknh/Zkne/Zknd tables of the RISC-V scalar crypto specification.
ZK_REG = {(0x30, 1), (0x30, 5), (0x20, 7), (0x20, 6), (0x20, 4), (0x04, 4), (0x04, 7), (0x05, 1), (0x05, 3),
          (0x14, 2), (0x14, 4)} | {(f7, 0) for f7 in (0x28, 0x29, 0x2A, 0x2B, 0x2E, 0x2F)}
# aes32esi/esmi/dsi/dsmi: funct7[4:0] = 10001/10011/10101/10111, bs in funct7[6:5], funct3 = 0
ZK_REG |= {((bs << 5) | lo, 0) for bs in range(4) for lo in (0b10001, 0b10011, 0b10101, 0b10111)}
# The B extension (Zba, Zbb, Zbs), the encodings Zbkb does not already have: sh1add/sh2add/sh3add, min/minu/max/maxu,
# bclr, bext, binv, bset
ZB_REG = {(0x10, 2), (0x10, 4), (0x10, 6), (0x05, 4), (0x05, 5), (0x05, 6), (0x05, 7), (0x24, 1), (0x24, 5), (0x34, 1), (0x14, 1)}
# Zicond: czero.eqz, czero.nez (also sent to the extension unit)
ZB_REG |= {(0x07, 5), (0x07, 7)}
ZK_REG |= ZB_REG
# OP_IMM: rori (funct7 0x30, funct3 5); the 12-bit-immediate forms
ZK_IMM_12 = {(0x687, 5), (0x698, 5), (0x08F, 5), (0x08F, 1), (0x100, 1), (0x101, 1), (0x102, 1), (0x103, 1)}
# B extension, OP_IMM: orc.b (12-bit immediate 0x287); clz, ctz, cpop, sext.b, sext.h (0x600, 0x601, 0x602, 0x604, 0x605);
# bclri, binvi, bseti, bexti (funct7, funct3)
ZB_IMM_12 = {(0x287, 5)} | {(0x600 + n, 1) for n in (0, 1, 2, 4, 5)}
ZB_IMM_F7 = {(0x24, 1), (0x34, 1), (0x14, 1), (0x24, 5)}
ZK_IMM_12 |= ZB_IMM_12


def is_zk(x):
    op, f3, f7, i12 = x & 0x7F, bits(x, 14, 12), bits(x, 31, 25), bits(x, 31, 20)
    if op == OP_REG: return (f7, f3) in ZK_REG
    if op == OP_IMM: return (f3 == 5 and f7 == 0x30) or (i12, f3) in ZK_IMM_12 or (f7, f3) in ZB_IMM_F7
    return False


def decode(x):
    """Expected control fields for a base-ISA (+M, Zicsr, scalar-crypto) word; None for the extension opcodes."""
    op, f3, f7 = x & 0x7F, bits(x, 14, 12), bits(x, 31, 25)
    d = {k: 0 for k in CTRL}
    if op in (OP_CUSTOM0, OP_CUSTOM1):
        return None
    if op == OP_LUI: d.update(reg_wr=1, alu_op=0b1111, alu_src=1, wb_sel=WB_ALU)
    elif op == OP_AUIPC: d.update(reg_wr=1, wb_sel=WB_AUIPC)
    elif op == OP_JAL: d.update(jal=1, reg_wr=1, wb_sel=WB_PC4)
    elif op == OP_JALR: d.update(jalr=1, reg_wr=1, alu_src=1, alu_op=0, wb_sel=WB_PC4)
    elif op == OP_BRANCH:
        br = {0: 1, 1: 2, 4: 3, 5: 4, 6: 5, 7: 6}.get(f3)
        if br is None: d["illegal"] = 1
        else: d["br_type"] = br
    elif op == OP_LOAD: d.update(mem_rd=1, reg_wr=1, alu_src=1, alu_op=0, wb_sel=WB_MEM, mem_width=f3 & 3, mem_sign=1 - (f3 >> 2))
    elif op == OP_STORE: d.update(mem_wr=1, alu_src=1, alu_op=0, mem_width=f3 & 3)
    elif op in (OP_IMM, OP_REG):
        d.update(reg_wr=1, wb_sel=WB_ALU)
        if op == OP_IMM: d["alu_src"] = 1
        if op == OP_REG and f7 == 1:
            d.update(muldiv_en=1, muldiv_op=f3, wb_sel=WB_MULDIV)
        else:
            sub = f7 >> 5 & 1
            d["alu_op"] = {0: (ALU_SUB if (op == OP_REG and sub) else ALU_ADD), 1: ALU_SLL, 2: ALU_SLT, 3: ALU_SLTU,
                           4: ALU_XOR, 5: ALU_SRA if sub else ALU_SRL, 6: ALU_OR, 7: ALU_AND}[f3]
            if is_zk(x): d["wb_sel"] = WB_DSP
    elif op == OP_SYSTEM:
        if f3 == 0:
            e = bits(x, 31, 20)
            if e == 0: d["ecall"] = 1
            elif e == 1: d["ebreak"] = 1
            elif e == 0x302: d["mret"] = 1
            elif e == 0x105 and bits(x, 11, 7) == 0 and bits(x, 19, 15) == 0: pass   # WFI: a hint, retires as a NOP
            else: d["illegal"] = 1
        else:
            d.update(csr_en=1, csr_op=f3, alu_src=1, alu_op=(ALU_PASS_B if f3 >> 2 else ALU_ADD),
                     csr_addr=bits(x, 31, 20), reg_wr=1, wb_sel=WB_CSR)
            a = bits(x, 31, 20)
            writes = (f3 & 3) == 1 or bits(x, 19, 15) != 0      # CSRRW/CSRRWI always write; CSRRS/CSRRC only with rs1 (zimm) != 0
            if not writes: d["csr_op"] = f3 & 4      # a read-only form: op[1:0] = 0, csr.v writes nothing
            if (a == 0x015 and (f3 & 2) and bits(x, 19, 15) == 0) \
               or not csr_implemented(a) or (a >> 10 == 3 and writes) or f3 == 4:   # Zkr: seed needs a write; unimplemented; read-only write; reserved funct3
                d.update(illegal=1, csr_en=0, reg_wr=0)
    elif op == OP_FENCE: d["fence"] = 1
    elif op == OP_AMO:       # LR.W, SC.W, AMO*.W: decoded as a word load (aq and rl, bits 26:25, are ignored); LR needs rs2 = x0
        f5 = bits(x, 31, 27)
        if f3 == 2 and f5 in AMO_F5 and not (f5 == 0b00010 and bits(x, 24, 20) != 0):
            d.update(mem_rd=1, reg_wr=1, alu_src=1, alu_op=0, wb_sel=WB_MEM, mem_width=2, mem_sign=1)
        else: d["illegal"] = 1
    else: d["illegal"] = 1
    return d


# ── RV32C expansion (RISC-V Vol 1 chapter 16 tables) ─────────────────────────────────────────────
def _r(rtype_f7, rs2, rs1, f3, rd, op): return (rtype_f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op
def _i(imm, rs1, f3, rd, op): return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op
def _s(imm, rs2, rs1, f3, op): return (((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | op
def _b(imm, rs2, rs1, f3):
    return (((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3F) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | \
           (((imm >> 1) & 0xF) << 8) | (((imm >> 11) & 1) << 7) | 0x63
def _u(imm20, rd, op): return ((imm20 & 0xFFFFF) << 12) | (rd << 7) | op
def _j(imm, rd):
    return (((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3FF) << 21) | (((imm >> 11) & 1) << 20) | \
           (((imm >> 12) & 0xFF) << 12) | (rd << 7) | 0x6F


def expand_c(c):
    """(expanded word, illegal) for a 16-bit compressed instruction c, per the RV32C tables. Returns
    (None, False) for the encodings the table leaves to the RTL's choice (illegal: any word is allowed)."""
    q, f3 = c & 3, bits(c, 15, 13)
    sx = lambda v, n: v - (1 << n) if v >> (n - 1) else v
    rd = bits(c, 11, 7); rs2 = bits(c, 6, 2); rdp = 8 + bits(c, 4, 2); rs1p = 8 + bits(c, 9, 7)
    if q == 0:
        if f3 == 0:
            nz = (bits(c, 10, 7) << 6) | (bits(c, 12, 11) << 4) | (bits(c, 5, 5) << 3) | (bits(c, 6, 6) << 2)
            return (None, True) if bits(c, 12, 5) == 0 else (_i(nz, 2, 0, rdp, OP_IMM), False)
        if f3 in (2, 6):
            off = (bits(c, 5, 5) << 6) | (bits(c, 12, 10) << 3) | (bits(c, 6, 6) << 2)
            return (_i(off, rs1p, 2, rdp, OP_LOAD), False) if f3 == 2 else (_s(off, rdp, rs1p, 2, OP_STORE), False)
        if f3 == 4:                                  # Zcb: c.lbu, c.lhu, c.lh, c.sb, c.sh (uimm[1:0] = bit 5, bit 6; halves: uimm[1] = bit 5)
            sel, b6, b5 = bits(c, 12, 10), bits(c, 6, 6), bits(c, 5, 5)
            if sel == 0: return _i((b5 << 1) | b6, rs1p, 4, rdp, OP_LOAD), False                  # c.lbu
            if sel == 1: return _i(b5 << 1, rs1p, 1 if b6 else 5, rdp, OP_LOAD), False             # c.lh (bit 6 set), c.lhu
            if sel == 2: return _s((b5 << 1) | b6, rdp, rs1p, 0, OP_STORE), False                  # c.sb
            if sel == 3 and not b6: return _s(b5 << 1, rdp, rs1p, 1, OP_STORE), False              # c.sh
        return None, True
    if q == 1:
        imm6 = sx((bits(c, 12, 12) << 5) | bits(c, 6, 2), 6)
        if f3 == 0: return _i(imm6, rd, 0, rd, OP_IMM), False
        if f3 in (1, 5):
            j = sx((bits(c, 12, 12) << 11) | (bits(c, 8, 8) << 10) | (bits(c, 10, 9) << 8) | (bits(c, 6, 6) << 7) |
                   (bits(c, 7, 7) << 6) | (bits(c, 2, 2) << 5) | (bits(c, 11, 11) << 4) | (bits(c, 5, 3) << 1), 12)
            return _j(j, 1 if f3 == 1 else 0), False
        if f3 == 2: return _i(imm6, 0, 0, rd, OP_IMM), False
        if f3 == 3:
            if rd == 2:
                n = sx((bits(c, 12, 12) << 9) | (bits(c, 4, 3) << 7) | (bits(c, 5, 5) << 6) | (bits(c, 2, 2) << 5) |
                       (bits(c, 6, 6) << 4), 10)
                return _i(n, 2, 0, 2, OP_IMM), False
            return _u(imm6, rd, OP_LUI), False
        if f3 == 4:
            sub = bits(c, 11, 10)
            if sub == 0: return _r(0x00, bits(c, 6, 2), rs1p, 5, rs1p, OP_IMM), False
            if sub == 1: return _r(0x20, bits(c, 6, 2), rs1p, 5, rs1p, OP_IMM), False
            if sub == 2: return _i(imm6, rs1p, 7, rs1p, OP_IMM), False
            sel = (bits(c, 12, 12) << 2) | bits(c, 6, 5)
            if sel == 6: return _r(0x01, rdp, rs1p, 0, rs1p, OP_REG), False                       # Zcb c.mul
            if sel == 7:                                                                           # Zcb one-operand forms
                k = bits(c, 4, 2)
                if k == 0: return _i(0xFF, rs1p, 7, rs1p, OP_IMM), False                          # c.zext.b: andi 255
                if k == 1: return _i(0x604, rs1p, 1, rs1p, OP_IMM), False                         # c.sext.b
                if k == 2: return _r(0x04, 0, rs1p, 4, rs1p, OP_REG), False                       # c.zext.h: pack with x0
                if k == 3: return _i(0x605, rs1p, 1, rs1p, OP_IMM), False                         # c.sext.h
                if k == 5: return _i(-1, rs1p, 4, rs1p, OP_IMM), False                            # c.not: xori -1
                return None, True                                                                  # 100 is c.zext.w (RV64), 110 and 111 reserved
            if sel >= 4: return None, True
            f7, ff3 = [(0x20, 0), (0, 4), (0, 6), (0, 7)][sel]
            return _r(f7, rdp, rs1p, ff3, rs1p, OP_REG), False
        off = sx((bits(c, 12, 12) << 8) | (bits(c, 6, 5) << 6) | (bits(c, 2, 2) << 5) | (bits(c, 11, 10) << 3) | (bits(c, 4, 3) << 1), 9)
        return _b(off, 0, rs1p, 0 if f3 == 6 else 1), False
    if q == 2:
        if f3 == 0: return _r(0, bits(c, 6, 2), rd, 1, rd, OP_IMM), False
        if f3 == 2:
            off = (bits(c, 3, 2) << 6) | (bits(c, 12, 12) << 5) | (bits(c, 6, 4) << 2)
            return _i(off, 2, 2, rd, OP_LOAD), False
        if f3 == 4:
            if bits(c, 12, 12) == 0:
                return (_i(0, rd, 0, 0, OP_JALR) if rs2 == 0 else _r(0, rs2, 0, 0, rd, OP_REG)), False
            if rs2 == 0: return (0x0010_0073 if rd == 0 else _i(0, rd, 0, 1, OP_JALR)), False
            return _r(0, rs2, rd, 0, rd, OP_REG), False
        if f3 == 6:
            off = (bits(c, 8, 7) << 6) | (bits(c, 12, 9) << 2)
            return _s(off, rs2, 2, 2, OP_STORE), False
        return None, True
    return None, False


def reserved_c(c):
    """Compressed encodings the specification reserves (or marks NSE on RV32). The RTL traps on them (illegal_c),
    as Spike does, since the compliance fix (bug 4). See the doc, section 'What the benches found'."""
    q, f3, rd = c & 3, bits(c, 15, 13), bits(c, 11, 7)
    imm6 = (bits(c, 12, 12) << 5) | bits(c, 6, 2)
    if q == 1 and f3 == 3 and rd == 2 and imm6 == 0: return "c.addi16sp nzimm=0"
    if q == 1 and f3 == 3 and rd != 2 and imm6 == 0: return "c.lui nzimm=0"
    if q == 2 and f3 == 2 and rd == 0: return "c.lwsp rd=0"
    if q == 2 and f3 == 4 and bits(c, 12, 12) == 0 and bits(c, 6, 2) == 0 and rd == 0: return "c.jr rs1=0"
    if (q == 2 and f3 == 0 or q == 1 and f3 == 4 and bits(c, 11, 10) in (0, 1)) and bits(c, 12, 12): return "shamt[5]=1 (RV32 NSE)"
    return None


# ── Zba, Zbb, Zbs (the B extension) and the Zbkb operations Zbb shares, from the RISC-V bit-manipulation
# specification: the result of a OP or OP-IMM word on rs1 = a and rs2 = b (or the immediate) ─────────
def _rotr(v, n): n &= 31; return ((v >> n) | (v << (32 - n))) & M32


def _clz(v): return 32 - v.bit_length()


def _ctz(v): return 32 if v == 0 else (v & -v).bit_length() - 1


def zb(x, a, b):
    """The B-extension result for the word x (None when x is not a B-extension or shared Zbkb operation)."""
    op, f3, f7, i12, rs2 = x & 0x7F, bits(x, 14, 12), bits(x, 31, 25), bits(x, 31, 20), bits(x, 24, 20)
    if op == OP_REG:
        sh = b & 31
        if (f7, f3) in ((0x10, 2), (0x10, 4), (0x10, 6)): return ((a << (f3 >> 1)) + b) & M32      # sh1add, sh2add, sh3add
        if f7 == 0x05 and f3 >= 4:                                                                  # min, minu, max, maxu
            lt = (a < b) if f3 & 1 else (sgn(a) < sgn(b))
            return (a if lt else b) if not f3 & 2 else (b if lt else a)
        if (f7, f3) == (0x24, 1): return a & ~(1 << sh) & M32                                       # bclr
        if (f7, f3) == (0x24, 5): return (a >> sh) & 1                                              # bext
        if (f7, f3) == (0x34, 1): return a ^ (1 << sh)                                              # binv
        if (f7, f3) == (0x14, 1): return a | (1 << sh)                                              # bset
        if (f7, f3) == (0x20, 7): return a & ~b & M32                                               # andn
        if (f7, f3) == (0x20, 6): return (a | ~b) & M32                                             # orn
        if (f7, f3) == (0x20, 4): return ~(a ^ b) & M32                                             # xnor
        if (f7, f3) == (0x30, 5): return _rotr(a, sh)                                               # ror
        if (f7, f3) == (0x30, 1): return _rotr(a, -sh)                                              # rol
        if (f7, f3) == (0x04, 4) and rs2 == 0: return a & 0xFFFF                                    # zext.h
        if (f7, f3) == (0x07, 5): return 0 if b == 0 else a                                         # Zicond: czero.eqz
        if (f7, f3) == (0x07, 7): return a if b == 0 else 0                                         # Zicond: czero.nez
        return None
    if op == OP_IMM:
        sh = rs2
        if (f7, f3) == (0x24, 1): return a & ~(1 << sh) & M32                                       # bclri
        if (f7, f3) == (0x24, 5): return (a >> sh) & 1                                              # bexti
        if (f7, f3) == (0x34, 1): return a ^ (1 << sh)                                              # binvi
        if (f7, f3) == (0x14, 1): return a | (1 << sh)                                              # bseti
        if (f7, f3) == (0x30, 5): return _rotr(a, sh)                                               # rori
        if i12 == 0x600 and f3 == 1: return _clz(a)
        if i12 == 0x601 and f3 == 1: return _ctz(a)
        if i12 == 0x602 and f3 == 1: return bin(a).count("1")
        if i12 == 0x604 and f3 == 1: return sgn(a, 8) & M32                                         # sext.b
        if i12 == 0x605 and f3 == 1: return sgn(a, 16) & M32                                        # sext.h
        if i12 == 0x287 and f3 == 5: return sum(0xFF << (8 * i) for i in range(4) if (a >> (8 * i)) & 0xFF)   # orc.b
        if i12 == 0x698 and f3 == 5: return int.from_bytes(a.to_bytes(4, "little"), "big")          # rev8
    return None
