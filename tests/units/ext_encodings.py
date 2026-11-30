"""The Xbrvdsp / address-generator / loop / GF / mod-q encodings, as the documentation tables list them
(doc/dsp_extension.md, doc/finite_fields.md, doc/lattice_crypto.md). One rule per instruction:
(name, major opcode, constraints on the fields, writes rd?). A field not named is free (random in the bench)."""
C0, C1 = 0x0B, 0x2B

# Each rule: dict of fixed fields among f3, f7, f7lo6 (funct7[5:0] with bit 6 free: the .lp forms), rd, rs1, rs2, imm
# imm is the 12-bit I-type immediate (instr[31:20]); an 'imms' set lists the allowed values.
RULES = [
    # custom-0: accumulator
    ("mac/dmac/msu[.lp]", C0, dict(f3=0, f7lo6={0, 1, 2}, rd=0), False),
    ("acc.set", C0, dict(f3=0, f7=4, rd=0, rs2=0), False),
    ("acc.seth", C0, dict(f3=0, f7=5, rd=0, rs2=0), False),
    ("acc.rd", C0, dict(f3=1, f7=0, rs1=0), True),
    ("acc.rdh", C0, dict(f3=2, f7=0, rs1=0), True),
    ("acc.rdl", C0, dict(f3=3, f7=0, rs1=0, rs2=0), True),
    ("acc.rdx", C0, dict(f3=3, f7=1, rs1=0, rs2=0), True),
    # custom-0 funct3 100: saturating and packed arithmetic
    ("sadd/ssub/radd16/rsub16/pk16", C0, dict(f3=4, f7={0, 1, 2, 3, 4}), True),
    # GF(2^8)
    ("gf.cfg", C0, dict(f3=5, f7=1, rd=0, rs2=0), False),
    ("gfmul4", C0, dict(f3=5, f7=0), True),
    ("gf.rd", C0, dict(f3=5, f7=2, rs1=0, rs2=0), True),
    # mod-q
    ("mq.cfg/mq.zeta", C0, dict(f3=6, f7={5, 6}, rd=0, rs2=0), False),
    ("mqmul2..ctsub2", C0, dict(f3=6, f7={0, 1, 2, 3, 4}), True),
    ("gsmul2", C0, dict(f3=6, f7=9), True),
    ("mq.rd/mq.rdz", C0, dict(f3=6, f7={7, 8}, rs1=0, rs2=0), True),
    # custom-1: address generators and the hardware loop
    ("ar.set/ar.cfg/ar.mode", C1, dict(f3=0, f7={0, 1, 3}, rs2=0, rd_hi0=4), False),   # rd = N (0..3)
    ("lp.set/lp.sets", C1, dict(f3=0, f7=2, rs2=0, rd_hi0=2), False),                  # rd = 0 or 1
    ("lp.setup", C1, dict(f3=6, rd=0, imm={0}), False),
    ("lp.end", C1, dict(f3=7, rd=0, imm={0}, rs1=0), False),
    ("lh.a/lw.a/lhu.a", C1, dict(f3={1, 2, 5}, rs1=0, imm=set(range(4))), True),        # imm = N (0..3)
    ("ar.rd/rds/rdm, lp.rd/rds", C1, dict(f3=3, rs1=0, imm=set(range(8)) | {8, 9} | set(range(12, 16))), True),
]


def _as_set(v):
    return v if isinstance(v, (set, frozenset)) else {v}


def matches(x, rule):
    name, op, c, wr = rule
    if x & 0x7F != op: return False
    f3, f7, rd, rs1, rs2, imm = (x >> 12) & 7, x >> 25, (x >> 7) & 31, (x >> 15) & 31, (x >> 20) & 31, x >> 20
    if "f3" in c and f3 not in _as_set(c["f3"]): return False
    if "f7" in c and f7 not in _as_set(c["f7"]): return False
    if "f7lo6" in c and (f7 & 0x3F) not in c["f7lo6"]: return False
    if "rd" in c and rd != c["rd"]: return False
    if "rs1" in c and rs1 != c["rs1"]: return False
    if "rs2" in c and rs2 != c["rs2"]: return False
    if "imm" in c and imm not in c["imm"]: return False
    if "rd_hi0" in c and rd >= c["rd_hi0"]: return False     # rd must be below this
    return True


def classify(x):
    """None if the word is not a documented custom encoding, else (name, writes_rd)."""
    for r in RULES:
        if matches(x, r): return r[0], r[3]
    return None


def sample(rule, rnd):
    """A random word the rule accepts."""
    name, op, c, wr = rule
    while True:
        f3 = rnd.choice(sorted(_as_set(c["f3"]))) if "f3" in c else rnd.randrange(8)
        f7 = rnd.choice(sorted(_as_set(c["f7"]))) if "f7" in c else (rnd.choice(sorted(c["f7lo6"])) | (rnd.randrange(2) << 6)) if "f7lo6" in c else rnd.randrange(128)
        rd = c.get("rd", rnd.randrange(c["rd_hi0"]) if "rd_hi0" in c else rnd.randrange(32))
        rs1 = c.get("rs1", rnd.randrange(32))
        rs2 = c.get("rs2", rnd.randrange(32))
        x = (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op
        if "imm" in c:
            x = (rnd.choice(sorted(c["imm"])) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op
        if matches(x, rule): return x
