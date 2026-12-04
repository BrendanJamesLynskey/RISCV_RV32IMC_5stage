"""CSR file bench: a cycle-accurate Python model of the machine-mode CSRs the core implements, driven by random
CSR operations, traps, mret, interrupt inputs and counter events; every output is compared every cycle."""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer

from bench_util import Cover, EDGE32, M32

MSTATUS, MIE, MTVEC, MSCRATCH, MEPC, MCAUSE, MTVAL, MIP = 0x300, 0x304, 0x305, 0x340, 0x341, 0x342, 0x343, 0x344
MISA = 0x301     # read-only: MXL 32, extensions A, C, I, M
MCYCLE, MINSTRET, MCYCLEH, MINSTRETH, MCOUNTINHIBIT = 0xB00, 0xB02, 0xB80, 0xB82, 0x320
CYCLE, INSTRET, CYCLEH, INSTRETH, MHARTID, SEED = 0xC00, 0xC02, 0xC80, 0xC82, 0xF14, 0x015
HPMC = [0xB03 + i for i in range(14)]; HPMCH = [0xB83 + i for i in range(14)]; HPME = [0x323 + i for i in range(14)]
UHPMC = [0xC03 + i for i in range(14)]
ADDRS = [MSTATUS, MIE, MTVEC, MSCRATCH, MEPC, MCAUSE, MTVAL, MIP, MCYCLE, MINSTRET, MCYCLEH, MINSTRETH, MCOUNTINHIBIT, CYCLE,
         INSTRET, CYCLEH, INSTRETH, MHARTID, SEED, MISA, 0x7C0, 0xB0F] + HPMC + HPMCH + HPME + UHPMC


class Model:
    def __init__(self):
        self.r = dict(mstatus=0, mie=0, mtvec=0, mscratch=0, mepc=0, mcause=0, mtval=0, mcycle=0, minstret=0, inhibit=0)
        self.hpmc = {i: 0 for i in range(3, 17)}
        self.hpme = {i: i - 2 for i in range(3, 17)}

    def mip(self, ext, tim): return (ext << 11) | (tim << 7)

    def read(self, a, ext, tim, seed):
        r = self.r
        if a == MSTATUS: return r["mstatus"] | 0x1800                 # MPP hardwired to M (bug 5)
        if a == MIE: return r["mie"]
        if a == MTVEC: return r["mtvec"]
        if a == MSCRATCH: return r["mscratch"]
        if a == MEPC: return r["mepc"]
        if a == MCAUSE: return r["mcause"]
        if a == MTVAL: return r["mtval"]
        if a == MIP: return self.mip(ext, tim)
        if a in (MCYCLE, CYCLE): return r["mcycle"] & M32
        if a in (MINSTRET, INSTRET): return r["minstret"] & M32
        if a in (MCYCLEH, CYCLEH): return r["mcycle"] >> 32
        if a in (MINSTRETH, INSTRETH): return r["minstret"] >> 32
        if a == MHARTID: return 0
        if a == MISA: return 0x40001107
        if a == SEED: return seed
        if a == MCOUNTINHIBIT: return r["inhibit"]
        n = a & 31
        if 3 <= n <= 16:
            hi = a >> 5
            if hi in (0x58, 0x60): return self.hpmc[n] & M32
            if hi in (0x5C, 0x64): return self.hpmc[n] >> 32
            if hi == 0x19: return self.hpme[n]
        return 0

    def step(self, i):
        """One clock edge with inputs i (a dict); returns nothing, updates the state. Reads use the pre-edge state."""
        r = self.r
        rd = self.read(i["addr"], i["ext"], i["tim"], i["seed"])
        op = i["op"] & 3
        nv = {1: i["wdata"], 2: rd | i["wdata"], 3: rd & ~i["wdata"] & M32}.get(op, rd)
        old = dict(r); oldh = dict(self.hpmc)
        if not old["inhibit"] & 1: r["mcycle"] = (old["mcycle"] + 1) & ((1 << 64) - 1)
        if i["retired"] and not old["inhibit"] & 4: r["minstret"] = (old["minstret"] + 1) & ((1 << 64) - 1)
        for n in range(3, 17):
            e = self.hpme[n]
            if not old["inhibit"] >> n & 1 and e != 0 and e <= 16 and i["hpm_ev"] >> (e - 1) & 1:
                self.hpmc[n] = (oldh[n] + 1) & ((1 << 64) - 1)
        if i["trap"]:
            r["mepc"], r["mcause"], r["mtval"] = i["trap_pc"], i["trap_cause"], i["trap_val"]
            r["mstatus"] = (r["mstatus"] & ~0x88) | (((old["mstatus"] >> 3) & 1) << 7)       # MPIE <- MIE, MIE <- 0
        else:
            if i["en"] and op:      # a read-only form (op 0 or 4: csrr, csrrs/csrrc with x0 or a zero zimm) writes nothing
                a = i["addr"]
                if a == MSTATUS: r["mstatus"] = nv & 0x88
                elif a == MIE: r["mie"] = nv
                elif a == MTVEC: r["mtvec"] = nv & ~3 & M32
                elif a == MSCRATCH: r["mscratch"] = nv
                elif a == MEPC: r["mepc"] = nv & ~1 & M32
                elif a == MCAUSE: r["mcause"] = nv
                elif a == MTVAL: r["mtval"] = nv
                elif a == MCYCLE: r["mcycle"] = (r["mcycle"] & ~M32) | nv
                elif a == MCYCLEH: r["mcycle"] = (r["mcycle"] & M32) | (nv << 32)
                elif a == MINSTRET: r["minstret"] = (r["minstret"] & ~M32) | nv
                elif a == MINSTRETH: r["minstret"] = (r["minstret"] & M32) | (nv << 32)
                elif a == MCOUNTINHIBIT: r["inhibit"] = nv
                else:
                    n = a & 31
                    if 3 <= n <= 16:
                        hi = a >> 5
                        if hi == 0x58: self.hpmc[n] = (self.hpmc[n] & ~M32) | nv
                        elif hi == 0x5C: self.hpmc[n] = (self.hpmc[n] & M32) | (nv << 32)
                        elif hi == 0x19: self.hpme[n] = nv & 31
            if i["mret"]:
                mst = r["mstatus"]
                mie_new = ((nv >> 7) & 1) if (i["en"] and op and i["addr"] == MSTATUS) else ((old["mstatus"] >> 7) & 1)
                r["mstatus"] = (mst & ~0x88) | (mie_new << 3) | 0x80

    def outs(self, ext, tim):
        r = self.r
        mip = self.mip(ext, tim)
        pend = int(bool(r["mstatus"] & 8) and bool(mip & r["mie"]))
        code = 11 if (mip & r["mie"] & (1 << 11)) else 7
        return dict(mtvec=r["mtvec"], pend=pend, code=code)

    def mepc_out(self, i, nv_fn):
        return None


def rand_inputs(rnd, hot):
    def w():
        return rnd.choice(EDGE32) if rnd.random() < .3 else rnd.getrandbits(32)
    addr = rnd.choice(hot) if rnd.random() < .85 else rnd.choice(ADDRS + [rnd.getrandbits(12)])
    return dict(en=int(rnd.random() < .6), addr=addr, op=rnd.choice([1, 1, 2, 3, 5, 6, 7, 0, 0, 4]), wdata=w(),
                trap=int(rnd.random() < .06), trap_cause=w(), trap_val=w(), trap_pc=w(), mret=int(rnd.random() < .06),
                ext=int(rnd.random() < .3), tim=int(rnd.random() < .3), retired=int(rnd.random() < .7), seed=w(),
                hpm_ev=rnd.getrandbits(16))


COUNTER_RW = [MCYCLE, MINSTRET, MCYCLEH, MINSTRETH] + HPMC + HPMCH


def high_a(a):
    return a in (MCYCLEH, CYCLEH, MINSTRETH, INSTRETH) or (a >> 5) in (0x5C, 0x64)


def near_boundary(rnd, focus):
    """Inputs that live around the 32-bit boundary of the counters (the counters count one cycle late and carry
    into the high half one cycle later: doc/performance_counters.md): writes of 0xFFFFFFFF and its neighbours,
    reads straight behind, mcountinhibit and event-number writes mixed in, events on most cycles."""
    def w():
        return rnd.choice([0xFFFF_FFFF, 0xFFFF_FFFE, 0xFFFF_FFFD, 0xFFFF_FFFF, 0, 1, 0x7FFF_FFFF]) if rnd.random() < .8 else rnd.getrandbits(32)
    r = rnd.random()
    if r < .5:      # the counter this stretch of the test is about: its machine and user addresses, both halves
        addr, op = rnd.choice([0xB00 + focus, 0xB80 + focus, 0xB80 + focus, 0xC00 + focus, 0xC80 + focus]), rnd.choice([1, 1, 2, 3, 0, 0, 4])
    elif r < .6: addr, op = rnd.choice(COUNTER_RW), rnd.choice([1, 1, 2, 3, 0, 0, 4])
    elif r < .8: addr, op = rnd.choice([CYCLE, INSTRET, CYCLEH, INSTRETH] + UHPMC + [0xC83 + rnd.randrange(14)]), rnd.choice([0, 0, 4, 1])
    elif r < .9: addr, op = MCOUNTINHIBIT, rnd.choice([1, 1, 1, 0, 2, 3])
    else: addr, op = rnd.choice(HPME), rnd.choice([1, 1, 0])
    wd = w()
    if addr == MCOUNTINHIBIT: wd = rnd.choice([0, 0, 0xFFFF_FFFF, rnd.getrandbits(32), 1, 4, 5])
    if addr in HPME: wd = rnd.randrange(0, 18)
    return dict(en=int(rnd.random() < (.45 if addr in COUNTER_RW else .5)), addr=addr, op=op, wdata=wd,
                trap=int(rnd.random() < .03), trap_cause=w(), trap_val=w(), trap_pc=w(), mret=0,
                ext=int(rnd.random() < .3), tim=int(rnd.random() < .3), retired=int(rnd.random() < .8), seed=w(),
                hpm_ev=rnd.getrandbits(16) | rnd.getrandbits(16))


@cocotb.test()
async def csr_random_against_model(dut):
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    cov = Cover("csr")
    cov.declare("csr", ["mstatus", "mie", "mtvec", "mscratch", "mepc", "mcause", "mtval", "mip", "mcycle", "minstret", "mcycleh",
                        "minstreth", "mcountinhibit", "user_alias_write", "hpmcounter", "hpmcounterh", "hpmevent", "seed", "mhartid", "misa", "unknown"])
    cov.declare("op", ["csrrw", "csrrs", "csrrc", "read_only"])
    cov.declare("event", ["trap", "mret", "irq_pending_ext", "irq_pending_timer", "irq_both_ext_wins", "csrw_mstatus_with_mret", "csrw_mepc_with_mret",
                          "trap_and_csr_same_cycle", "inhibit_cycle", "inhibit_instret", "hpm_count", "hpm_inhibited", "hpm_event_reassign"])
    # The counters' late count (registered event, 32 + 32 bits, carry one cycle later): each of these is a case a
    # read, a write or mcountinhibit must still see exactly
    cov.declare("late_count", ["low_wraps", "low_wraps_then_high_read", "low_wraps_then_low_read", "read_after_event",
                               "write_low_at_wrap", "write_high_at_wrap", "write_high_after_wrap", "write_low_after_event", "write_high_after_event",
                               "csrrs_counter_after_event", "inhibit_set_after_event", "inhibit_clear_before_event",
                               "trap_cycle_event_kept", "write_low_with_event_dropped",
                               "read_only_counter_keeps_event", "read_only_low_at_wrap", "read_only_high_after_wrap", "read_only_inhibit_keeps_value"])
    cov.declare("read_only", ["mstatus_kept", "mie_kept", "mscratch_kept", "mepc_kept", "mepc_out_unforwarded", "mret_ignores_read_of_mstatus", "mcountinhibit_kept", "hpmevent_kept"])
    names = {MSTATUS: "mstatus", MIE: "mie", MTVEC: "mtvec", MSCRATCH: "mscratch", MEPC: "mepc", MCAUSE: "mcause", MTVAL: "mtval", MIP: "mip",
             MCYCLE: "mcycle", MINSTRET: "minstret", MCYCLEH: "mcycleh", MINSTRETH: "minstreth", MCOUNTINHIBIT: "mcountinhibit", MHARTID: "mhartid", SEED: "seed", MISA: "misa"}
    m = Model()
    dut.rst_n.value = 0
    for s in ("csr_en", "csr_addr", "csr_op", "csr_wdata", "trap_enter", "trap_cause", "trap_val", "trap_pc", "mret", "ext_irq", "timer_irq",
              "instr_retired", "seed_val", "hpm_ev"):
        getattr(dut, s).value = 0
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    rnd = random.Random(61)
    hot = [MSTATUS, MIE, MTVEC, MSCRATCH, MEPC, MCAUSE, MTVAL, MIP, MCOUNTINHIBIT, MCYCLE, MINSTRETH, HPME[0], HPME[5], HPMC[0], HPMC[5], HPMCH[3], MCYCLEH, CYCLE, SEED, MISA]
    prev_ev = {}          # per counter: did it count at the previous clock edge
    prev_wrap = set()     # counters whose low half wrapped at the previous clock edge
    for cyc in range(60000):
        i = rand_inputs(rnd, hot) if cyc < 30000 else near_boundary(rnd, ([0, 2] + list(range(3, 17)))[(cyc // 120) % 16])
        if cyc % 997 == 0: i["en"], i["addr"], i["op"], i["wdata"] = 1, MCOUNTINHIBIT, 1, 0      # let the counters run now and then
        # drive on the falling edge; the rising edge in between samples them
        dut.csr_en.value, dut.csr_addr.value, dut.csr_op.value, dut.csr_wdata.value = i["en"], i["addr"], i["op"], i["wdata"]
        dut.trap_enter.value, dut.trap_cause.value, dut.trap_val.value, dut.trap_pc.value = i["trap"], i["trap_cause"], i["trap_val"], i["trap_pc"]
        dut.mret.value, dut.ext_irq.value, dut.timer_irq.value, dut.instr_retired.value = i["mret"], i["ext"], i["tim"], i["retired"]
        dut.seed_val.value, dut.hpm_ev.value = i["seed"], i["hpm_ev"]
        await Timer(1, "ns")
        # combinational outputs, before the edge
        want_rd = m.read(i["addr"], i["ext"], i["tim"], i["seed"])
        assert int(dut.csr_rdata.value) == want_rd, f"cycle {cyc}: read {i['addr']:#05x} got {int(dut.csr_rdata.value):#x}, want {want_rd:#x}\n{m.r}"
        o = m.outs(i["ext"], i["tim"])
        assert int(dut.mtvec_out.value) == o["mtvec"], f"cycle {cyc}: mtvec_out"
        assert int(dut.irq_pending.value) == o["pend"], f"cycle {cyc}: irq_pending {int(dut.irq_pending.value)} want {o['pend']} (mstatus {m.r['mstatus']:#x} mie {m.r['mie']:#x})"
        if o["pend"]: assert int(dut.irq_code.value) == o["code"], f"cycle {cyc}: irq_code"
        # mepc_out: the value an mret in the same cycle returns to (forwarded from a CSR write to mepc)
        op = i["op"] & 3
        nv = {1: i["wdata"], 2: want_rd | i["wdata"], 3: want_rd & ~i["wdata"] & M32}.get(op, want_rd)
        want_mepc = (nv & ~1 & M32) if (i["en"] and op and i["addr"] == MEPC) else m.r["mepc"]
        assert int(dut.mepc_out.value) == want_mepc, f"cycle {cyc}: mepc_out {int(dut.mepc_out.value):#x}, want {want_mepc:#x}"
        assert int(dut.seed_rd.value) == int(i["en"] and i["addr"] == SEED)
        # coverage
        if i["en"]:
            a = i["addr"]; cov.hit("op", ["read_only", "csrrw", "csrrs", "csrrc"][op])
            n = names.get(a)
            if n: cov.hit("csr", n)
            elif a in (CYCLE, INSTRET, CYCLEH, INSTRETH): cov.hit("csr", "user_alias_write")
            elif a in HPMC + UHPMC: cov.hit("csr", "hpmcounter")
            elif a in HPMCH: cov.hit("csr", "hpmcounterh")
            elif a in HPME: cov.hit("csr", "hpmevent")
            else: cov.hit("csr", "unknown")
        if i["trap"]: cov.hit("event", "trap")
        if i["trap"] and i["en"]: cov.hit("event", "trap_and_csr_same_cycle")
        wr = i["en"] and op != 0
        if i["en"] and not wr and not i["trap"]:
            for k, nm in ((MSTATUS, "mstatus_kept"), (MIE, "mie_kept"), (MSCRATCH, "mscratch_kept"), (MEPC, "mepc_kept"), (MCOUNTINHIBIT, "mcountinhibit_kept")):
                if i["addr"] == k: cov.hit("read_only", nm)
            if i["addr"] in HPME: cov.hit("read_only", "hpmevent_kept")
            if i["addr"] == MEPC and i["mret"]: cov.hit("read_only", "mepc_out_unforwarded")
            if i["addr"] == MSTATUS and i["mret"]: cov.hit("read_only", "mret_ignores_read_of_mstatus")
        if i["mret"]: cov.hit("event", "mret")
        if i["mret"] and wr and i["addr"] == MSTATUS: cov.hit("event", "csrw_mstatus_with_mret")
        if i["mret"] and wr and i["addr"] == MEPC: cov.hit("event", "csrw_mepc_with_mret")
        if o["pend"] and i["ext"] and m.r["mie"] >> 11 & 1: cov.hit("event", "irq_pending_ext")
        if o["pend"] and i["tim"] and m.r["mie"] >> 7 & 1 and not (i["ext"] and m.r["mie"] >> 11 & 1): cov.hit("event", "irq_pending_timer")
        if o["pend"] and i["ext"] and i["tim"] and m.r["mie"] >> 11 & 1 and m.r["mie"] >> 7 & 1: cov.hit("event", "irq_both_ext_wins")
        if m.r["inhibit"] & 1: cov.hit("event", "inhibit_cycle")
        if m.r["inhibit"] & 4 and i["retired"]: cov.hit("event", "inhibit_instret")
        for n in range(3, 17):
            e = m.hpme[n]
            if 0 < e <= 16 and i["hpm_ev"] >> (e - 1) & 1:
                cov.hit("event", "hpm_inhibited" if m.r["inhibit"] >> n & 1 else "hpm_count")
        if i["en"] and i["addr"] in HPME: cov.hit("event", "hpm_event_reassign")
        # the late count's cases (before the step: the state the read and the write see)
        cur_ev, cur_wrap = {}, set()
        for n in [0, 2] + list(range(3, 17)):
            if n == 0: cur_ev[n] = not m.r["inhibit"] & 1
            elif n == 2: cur_ev[n] = bool(i["retired"]) and not m.r["inhibit"] & 4
            else:
                e = m.hpme[n]
                cur_ev[n] = (not m.r["inhibit"] >> n & 1) and 0 < e <= 16 and bool(i["hpm_ev"] >> (e - 1) & 1)
            val = m.r["mcycle"] if n == 0 else m.r["minstret"] if n == 2 else m.hpmc[n]
            if cur_ev[n] and val & M32 == M32: cur_wrap.add(n); cov.hit("late_count", "low_wraps")
        a, cn = i["addr"], i["addr"] & 31
        rd_n = {MCYCLE: 0, CYCLE: 0, MCYCLEH: 0, CYCLEH: 0, MINSTRET: 2, INSTRET: 2, MINSTRETH: 2, INSTRETH: 2}.get(a, cn if 3 <= cn <= 16 and a >> 5 in (0x58, 0x5C, 0x60, 0x64) else None)
        if rd_n is not None:
            high = a in (MCYCLEH, CYCLEH, MINSTRETH, INSTRETH) or (a >> 5) in (0x5C, 0x64)
            if rd_n in prev_wrap: cov.hit("late_count", "low_wraps_then_high_read" if high else "low_wraps_then_low_read")
            if prev_ev.get(rd_n): cov.hit("late_count", "read_after_event")
            if wr and not i["trap"] and a in COUNTER_RW:
                if (a >> 5) == 0x58 or a in (MCYCLE, MINSTRET):
                    if cur_ev[rd_n] and rd_n in cur_wrap: cov.hit("late_count", "write_low_at_wrap")
                    if prev_ev.get(rd_n): cov.hit("late_count", "write_low_after_event")
                    if cur_ev[rd_n]: cov.hit("late_count", "write_low_with_event_dropped")
                else:
                    if cur_ev[rd_n] and rd_n in cur_wrap: cov.hit("late_count", "write_high_at_wrap")
                    if rd_n in prev_wrap: cov.hit("late_count", "write_high_after_wrap")
                    if prev_ev.get(rd_n): cov.hit("late_count", "write_high_after_event")
                if op in (2, 3): cov.hit("late_count", "csrrs_counter_after_event") if prev_ev.get(rd_n) else None
        if i["en"] and not wr and not i["trap"] and rd_n is not None:
            if cur_ev[rd_n]: cov.hit("late_count", "read_only_counter_keeps_event")
            if cur_ev[rd_n] and rd_n in cur_wrap and not high_a(a): cov.hit("late_count", "read_only_low_at_wrap")
            if rd_n in prev_wrap and high_a(a): cov.hit("late_count", "read_only_high_after_wrap")
        if i["en"] and not wr and not i["trap"] and a == MCOUNTINHIBIT and m.r["inhibit"]: cov.hit("late_count", "read_only_inhibit_keeps_value")
        if i["en"] and not i["trap"] and a == MCOUNTINHIBIT and any(prev_ev.values()): cov.hit("late_count", "inhibit_set_after_event")
        if i["en"] and not i["trap"] and a == MCOUNTINHIBIT and m.r["inhibit"] & 5 and any(cur_ev.values()): cov.hit("late_count", "inhibit_clear_before_event")
        if i["trap"] and any(cur_ev.values()): cov.hit("late_count", "trap_cycle_event_kept")
        prev_ev, prev_wrap = cur_ev, cur_wrap
        m.step(i)
        await FallingEdge(dut.clk)
        # a state check through the dashboard port: minstret and the hpm counters' low words
        if cyc % 50 == 0:
            pc = int(dut.perf_cnt.value)
            assert pc & M32 == m.r["minstret"] & M32, f"cycle {cyc}: perf_cnt minstret"
            for n in range(3, 17):
                assert (pc >> ((n - 2) * 32)) & M32 == m.hpmc[n] & M32, f"cycle {cyc}: perf_cnt hpm{n}"
    cov.close()
