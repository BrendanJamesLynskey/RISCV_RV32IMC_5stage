#!/usr/bin/env python3
"""Compare compressed_decoder's illegal_c, for every 16-bit compressed encoding, with the
RV32C tables of the RISC-V unprivileged spec (RV32IMC, no F/D) with Zcb. Usage: check_rvc_reserved.py <dump>
HINTs (rd = x0 forms, shamt = 0 forms) are legal; reserved encodings are illegal."""
import sys


def illegal(c):
    op, f3 = c & 3, c >> 13
    b12, rd, rs2 = (c >> 12) & 1, (c >> 7) & 31, (c >> 2) & 31
    imm6 = (b12 << 5) | rs2
    if op == 0:
        if f3 == 0: return ((c >> 5) & 0xff) == 0          # c.addi4spn, nzuimm = 0
        if f3 == 4:                                        # Zcb: c.lbu, c.lhu, c.lh, c.sb, c.sh; the rest reserved
            sel = (c >> 10) & 7
            return sel > 3 or (sel == 3 and (c >> 6) & 1)
        return f3 not in (2, 6)                            # c.lw, c.sw; the rest are FP/reserved
    if op == 1:
        if f3 == 3: return imm6 == 0                       # c.addi16sp / c.lui, nzimm = 0
        if f3 == 4:
            sub = (c >> 10) & 3
            if sub in (0, 1): return b12 == 1              # c.srli / c.srai, shamt[5] = 1
            if sub == 3 and b12 == 0: return False         # c.sub, c.xor, c.or, c.and
            if sub == 3:                                   # c.subw/c.addw (RV64) reserved; Zcb c.mul and the one-operand forms
                sel = (c >> 5) & 3
                if sel < 2: return True
                return sel == 3 and ((c >> 2) & 7) in (4, 6, 7)   # c.zext.w (RV64 only), and the two reserved
        return False
    if op == 2:
        if f3 == 0: return b12 == 1                        # c.slli, shamt[5] = 1
        if f3 == 2: return rd == 0                         # c.lwsp, rd = x0
        if f3 == 4: return b12 == 0 and rs2 == 0 and rd == 0   # c.jr, rs1 = x0
        return f3 != 6                                     # c.swsp; the rest are FP
    raise ValueError


bad = n = ill = 0
for line in open(sys.argv[1]):
    h, v = line.split()
    c = int(h, 16)
    n += 1
    ill += int(v)
    if bool(int(v)) != illegal(c):
        bad += 1
        if bad <= 20:
            print(f"MISMATCH {h}: core illegal_c={v}, spec {'illegal' if illegal(c) else 'legal'}")
print(f"{n} compressed encodings, {ill} illegal in the core, {bad} differ from the spec tables")
sys.exit(1 if bad or n != 49152 else 0)
