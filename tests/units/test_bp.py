"""Branch predictor bench (clocked): the default build (BP_KIND 2, 256-entry BHT, 64-entry BTB, a 4-entry
return-address stack, JALR predicted from the BTB) against a model written from doc/branch_prediction.md and the
hint table of the unprivileged specification (section 2.5, "Return-address stack prediction hints").

Each cycle drives a fetch address and an update, then compares the four combinational outputs (pred_valid,
pred_taken, pred_target, pred_ret) before the edge. The core never resolves a branch and a jump in the same cycle,
so the stimulus never does either. Addresses come from a small pool with BTB and BHT aliases (128 bytes and 64 KB
apart), so hits, misses, replacements and stack wrap-around are all common."""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer

from bench_util import M32, Cover

BHT, BTB, RAS, JALR_BTB = 256, 64, 4, 1
LINK = (1, 5)


class Model:
    def __init__(self):
        self.bht = [1] * BHT
        self.btb = [dict(v=0, tag=0, tgt=0, jmp=0, push=0, pop=0) for _ in range(BTB)]
        self.s, self.c = [0] * RAS, [0] * RAS          # return addresses (bit 0 is always 0)
        self.sp = self.cp = 0                           # index of the top entry

    def predict(self, pc):
        e = self.btb[(pc >> 1) % BTB]
        valid = int(e["v"] and e["tag"] == pc >> 7)
        taken = int(bool(self.bht[(pc >> 1) % BHT] >> 1) or bool(e["jmp"]))
        tgt = self.s[self.sp] if e["pop"] else e["tgt"]
        return dict(pred_valid=valid, pred_taken=taken, pred_target=tgt, pred_ret=e["pop"]), e

    @staticmethod
    def action(jalr, rd, rs1):
        """(push, pop) for a jump, by the hint table."""
        rdl, rsl = rd in LINK, bool(jalr) and rs1 in LINK
        return int(rdl), int(rsl and (not rdl or rd != rs1))

    @staticmethod
    def apply(stk, ptr, push, pop, link):
        stk = list(stk)
        if push and pop:
            stk[ptr] = link
        elif push:
            ptr = (ptr + 1) % RAS
            stk[ptr] = link
        elif pop:
            ptr = (ptr - 1) % RAS
        return stk, ptr

    def step(self, i):
        o, e = self.predict(i["pc"])
        # speculative stack: a predicted call or return passed to ID (the BTB as it was this cycle)
        s_push = i["fire"] and o["pred_valid"] and e["push"]
        s_pop = i["fire"] and o["pred_valid"] and e["pop"]
        # committed stack, and the BTB, from the jump leaving EX
        push, pop = self.action(i["jalr"], i["rd"], i["rs1"])
        cpush, cpop = i["jump"] and push, i["jump"] and pop
        self.c, self.cp = self.apply(self.c, self.cp, cpush, cpop, i["link"] & ~1)
        if i["restore"]:
            self.s, self.sp = list(self.c), self.cp
        else:
            self.s, self.sp = self.apply(self.s, self.sp, s_push, s_pop, i["pred_link"] & ~1)
        btb_jump = i["jump"] and (not i["jalr"] or pop or JALR_BTB)
        if (i["br"] and i["taken"]) or btb_jump:
            self.btb[(i["upc"] >> 1) % BTB] = dict(v=1, tag=i["upc"] >> 7, tgt=i["target"], jmp=int(bool(btb_jump)),
                                                   push=int(bool(btb_jump and push)), pop=int(bool(btb_jump and pop)))
        if i["br"]:
            k = (i["upc"] >> 1) % BHT
            self.bht[k] = min(3, self.bht[k] + 1) if i["taken"] else max(0, self.bht[k] - 1)
        return dict(s_push=s_push, s_pop=s_pop, cpush=cpush, cpop=cpop, btb_jump=btb_jump, entry=e, o=o)


def pool():
    base = [0x8000_0000 + 2 * k for k in range(0, 48, 3)]
    return base + [a + 128 for a in base[:4]] + [a + 0x1_0000 for a in base[:4]] + [a + 512 for a in base[4:8]]


def rand_inputs(rnd, pcs):
    i = dict(pc=rnd.choice(pcs), fire=int(rnd.random() < .7), pred_link=rnd.getrandbits(32), br=0, jump=0, jalr=0, rd=0, rs1=0,
             upc=rnd.choice(pcs), taken=0, target=rnd.getrandbits(32) & ~1, link=rnd.getrandbits(32), restore=int(rnd.random() < .08))
    r = rnd.random()
    if r < .3:
        i.update(br=1, taken=int(rnd.random() < .6))
    elif r < .7:
        i.update(jump=1, jalr=int(rnd.random() < .6), rd=rnd.choice([0, 1, 5, 1, 5, 0, 2]), rs1=rnd.choice([1, 5, 1, 5, 6, 0]))
    return i


DRIVE = dict(pc="pc", fire="pred_fire", pred_link="pred_link", br="update_en", upc="update_pc", taken="update_taken", target="update_target",
             jump="update_jump", jalr="update_jalr", rd="update_rd", rs1="update_rs1", link="update_link", restore="restore")


@cocotb.test()
async def bp_random_against_model(dut):
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    cov = Cover("bp")
    cov.declare("stack", ["spec_push", "spec_pop", "spec_pop_push", "commit_push", "commit_pop", "commit_pop_push", "commit_push_rd_eq_rs1",
                          "x5_link", "overflow_wrap", "underflow_wrap", "restore", "restore_with_commit", "restore_over_fire"])
    cov.declare("predict", ["miss", "branch_hit_taken", "branch_hit_not_taken", "jump_over_bht_not_taken", "return_from_stack",
                            "jalr_from_btb", "jalr_x0_non_link_learned", "entry_replaced"])
    m = Model()
    dut.rst_n.value = 0
    for s in DRIVE.values():
        getattr(dut, s).value = 0
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    rnd = random.Random(71)
    pcs = pool()
    for cyc in range(40000):
        i = rand_inputs(rnd, pcs)
        for k, s in DRIVE.items():
            getattr(dut, s).value = i[k] & M32
        await Timer(1, "ns")
        want, e = m.predict(i["pc"])
        got = {k: int(getattr(dut, k).value) for k in want}
        assert got == want, f"cycle {cyc}: inputs {i}\n got {got}\nwant {want}\nstack {m.s} top {m.sp}"
        sp0, cp0 = m.sp, m.cp
        old = m.btb[(i["upc"] >> 1) % BTB].copy()
        d = m.step(i)
        # coverage
        o = d["o"]
        if not o["pred_valid"]: cov.hit("predict", "miss")
        elif e["pop"]: cov.hit("predict", "return_from_stack")
        elif e["jmp"]:
            if not (m.bht[(i["pc"] >> 1) % BHT] >> 1): cov.hit("predict", "jump_over_bht_not_taken")
        else: cov.hit("predict", "branch_hit_taken" if o["pred_taken"] else "branch_hit_not_taken")
        if d["btb_jump"] and i["jalr"] and not d["cpop"]:
            cov.hit("predict", "jalr_from_btb")
            if i["rd"] == 0 and i["rs1"] not in LINK: cov.hit("predict", "jalr_x0_non_link_learned")
        if old["v"] and ((i["br"] and i["taken"]) or d["btb_jump"]) and old["tag"] != i["upc"] >> 7: cov.hit("predict", "entry_replaced")
        if not i["restore"]:
            if d["s_push"] and d["s_pop"]: cov.hit("stack", "spec_pop_push")
            elif d["s_push"]:
                cov.hit("stack", "spec_push")
                if sp0 == RAS - 1: cov.hit("stack", "overflow_wrap")
            elif d["s_pop"]:
                cov.hit("stack", "spec_pop")
                if sp0 == 0: cov.hit("stack", "underflow_wrap")
        else:
            cov.hit("stack", "restore")
            if d["cpush"] or d["cpop"]: cov.hit("stack", "restore_with_commit")
            if d["s_push"] or d["s_pop"]: cov.hit("stack", "restore_over_fire")
        if d["cpush"] and d["cpop"]: cov.hit("stack", "commit_pop_push")
        elif d["cpush"]:
            cov.hit("stack", "commit_push")
            if i["jalr"] and i["rd"] == i["rs1"]: cov.hit("stack", "commit_push_rd_eq_rs1")
        elif d["cpop"]: cov.hit("stack", "commit_pop")
        if i["jump"] and 5 in (i["rd"], i["rs1"] if i["jalr"] else -1) and (d["cpush"] or d["cpop"]): cov.hit("stack", "x5_link")
        await FallingEdge(dut.clk)
    cov.close()


@cocotb.test()
async def bp_call_return_sequence(dut):
    """A directed run: calls six deep from distinct sites, then the six returns, as the core would fire them. With four
    entries the four innermost returns are predicted, the two outermost read overwritten entries; then a redirect with
    a call committing in the same cycle puts the speculative stack back to the committed one."""
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    dut.rst_n.value = 0
    for s in DRIVE.values():
        getattr(dut, s).value = 0
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1

    async def cyc(**kw):
        for k, s in DRIVE.items():
            getattr(dut, s).value = kw.get(k, 0) & M32
        await Timer(1, "ns")
        out = {k: int(getattr(dut, k).value) for k in ("pred_valid", "pred_taken", "pred_target", "pred_ret")}
        await FallingEdge(dut.clk)
        return out

    calls = [0x8000_0100 + 4 * n for n in range(6)]          # call sites, each a jal ra (BTB entries 0, 2, .. 10)
    rets = [0x8000_0140 + 4 * n for n in range(6)]           # return sites, each a jalr x0, 0(ra) (entries 32 .. 42)
    for pc in calls:                                         # teach the BTB: commit each call and each return once
        await cyc(jump=1, upc=pc, rd=1, target=0x9000_0000, link=pc + 4)
    for pc in rets:
        await cyc(jump=1, jalr=1, upc=pc, rd=0, rs1=1, target=0x1234_5678)
    await cyc(restore=1)
    for pc in calls:                                         # predicted calls: taken, to the BTB target, no stack read
        o = await cyc(pc=pc, fire=1, pred_link=pc + 4)
        assert o["pred_valid"] and o["pred_taken"] and not o["pred_ret"] and o["pred_target"] == 0x9000_0000, o
    got = []
    for n in range(6):                                       # the six returns, innermost first
        o = await cyc(pc=rets[n], fire=1)
        assert o["pred_valid"] and o["pred_taken"] and o["pred_ret"], o
        got.append(o["pred_target"])
    want = [c + 4 for c in reversed(calls)]
    assert got[:4] == want[:4], f"innermost four returns: got {[hex(x) for x in got]}, want {[hex(x) for x in want]}"
    assert got[4:] != want[4:], "a 4-entry stack cannot hold six calls"
    # a wrong-path call pushes; a redirect in the cycle a real call commits gives the committed stack plus that call
    await cyc(pc=calls[0], fire=1, pred_link=0xDEAD_0000)
    await cyc(restore=1, jump=1, upc=calls[1], rd=1, target=0x9000_0000, link=0x4444_4444)
    o = await cyc(pc=rets[0], fire=0)
    assert o["pred_target"] == 0x4444_4444, hex(o["pred_target"])
