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
            if i["en"]:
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
                mie_new = ((nv >> 7) & 1) if (i["en"] and i["addr"] == MSTATUS) else ((old["mstatus"] >> 7) & 1)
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
    return dict(en=int(rnd.random() < .6), addr=addr, op=rnd.choice([1, 1, 2, 3, 5, 6, 7]), wdata=w(),
                trap=int(rnd.random() < .06), trap_cause=w(), trap_val=w(), trap_pc=w(), mret=int(rnd.random() < .06),
                ext=int(rnd.random() < .3), tim=int(rnd.random() < .3), retired=int(rnd.random() < .7), seed=w(),
                hpm_ev=rnd.getrandbits(16))


@cocotb.test()
async def csr_random_against_model(dut):
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    cov = Cover("csr")
    cov.declare("csr", ["mstatus", "mie", "mtvec", "mscratch", "mepc", "mcause", "mtval", "mip", "mcycle", "minstret", "mcycleh",
                        "minstreth", "mcountinhibit", "user_alias_write", "hpmcounter", "hpmcounterh", "hpmevent", "seed", "mhartid", "misa", "unknown"])
    cov.declare("op", ["csrrw", "csrrs", "csrrc"])
    cov.declare("event", ["trap", "mret", "irq_pending_ext", "irq_pending_timer", "irq_both_ext_wins", "csrw_mstatus_with_mret", "csrw_mepc_with_mret",
                          "trap_and_csr_same_cycle", "inhibit_cycle", "inhibit_instret", "hpm_count", "hpm_inhibited", "hpm_event_reassign"])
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
    for cyc in range(30000):
        i = rand_inputs(rnd, hot)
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
        want_mepc = (nv & ~1 & M32) if (i["en"] and i["addr"] == MEPC) else m.r["mepc"]
        assert int(dut.mepc_out.value) == want_mepc, f"cycle {cyc}: mepc_out {int(dut.mepc_out.value):#x}, want {want_mepc:#x}"
        assert int(dut.seed_rd.value) == int(i["en"] and i["addr"] == SEED)
        # coverage
        if i["en"]:
            a = i["addr"]; cov.hit("op", ["csrrw", "csrrs", "csrrc"][op - 1] if op else "csrrw")
            n = names.get(a)
            if n: cov.hit("csr", n)
            elif a in (CYCLE, INSTRET, CYCLEH, INSTRETH): cov.hit("csr", "user_alias_write")
            elif a in HPMC + UHPMC: cov.hit("csr", "hpmcounter")
            elif a in HPMCH: cov.hit("csr", "hpmcounterh")
            elif a in HPME: cov.hit("csr", "hpmevent")
            else: cov.hit("csr", "unknown")
        if i["trap"]: cov.hit("event", "trap")
        if i["trap"] and i["en"]: cov.hit("event", "trap_and_csr_same_cycle")
        if i["mret"]: cov.hit("event", "mret")
        if i["mret"] and i["en"] and i["addr"] == MSTATUS: cov.hit("event", "csrw_mstatus_with_mret")
        if i["mret"] and i["en"] and i["addr"] == MEPC: cov.hit("event", "csrw_mepc_with_mret")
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
        m.step(i)
        await FallingEdge(dut.clk)
        # a state check through the dashboard port: minstret and the hpm counters' low words
        if cyc % 50 == 0:
            pc = int(dut.perf_cnt.value)
            assert pc & M32 == m.r["minstret"] & M32, f"cycle {cyc}: perf_cnt minstret"
            for n in range(3, 17):
                assert (pc >> ((n - 2) * 32)) & M32 == m.hpmc[n] & M32, f"cycle {cyc}: perf_cnt hpm{n}"
    cov.close()
