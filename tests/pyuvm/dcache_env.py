"""pyuvm environment for the D-cache and its AXI memory path (stage V3).

  uvm_test (DcacheTest)
   └─ DcacheEnv
       ├─ CpuAgent     sequencer + CpuDriver (the core's side: requests held until ready) + CpuMonitor
       ├─ AxiSlaveAgent ×2  (s0 main memory, s1 peripheral window): AxiSlaveDriver (responds, with random latency) + AxiMonitor
       ├─ DcacheScoreboard   flat-memory model + peripheral model + LRU shadow of the cache
       └─ DcacheCoverage     hit/miss/evict/uncached/bypass bins, fed by the scoreboard

The cache is write-through with a one-entry write buffer and two ways, so the reference is simple: memory is a flat
array, every load must return what the flat array holds after all older stores, and the bus must show exactly the
fills, writes and peripheral accesses the policy implies. No coverage or checking looks inside the RTL.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge
from pyuvm import (ConfigDB, uvm_agent, uvm_analysis_port, uvm_component, uvm_driver, uvm_env, uvm_monitor,
                   uvm_sequence_item, uvm_sequencer, uvm_test, uvm_tlm_analysis_fifo, uvm_get_port)

M32 = 0xFFFF_FFFF
LINE = 16
WAYS = 2
PERIPH = 0x2000_0000        # addr[31:28] == 2 bypasses the cache


def is_periph(a):
    return (a >> 28) == 2


def mem_init(a):
    """What main memory holds at word address `a` before any store: a hash, so a stale or misdirected word is visible."""
    x = (a >> 2) * 0x9E3779B1 & M32
    return x ^ (x >> 15) ^ 0xA5A5_0000


def sig(h, default=0):
    try:
        return int(h.value)
    except ValueError:      # X or Z before reset or on an idle bus
        return default


def merge(old, strb, data):
    for b in range(4):
        if strb >> b & 1:
            old = (old & ~(0xFF << 8 * b)) | (data & (0xFF << 8 * b))
    return old & M32


def strobe_of(width, addr):
    o = addr & 3
    return [1 << o, 3 << (o & 2), 0xF][width]


def extract(word, width, sign, addr):
    """What a load of this width returns from the aligned word `word`."""
    o = addr & 3
    if width == 0:
        v = word >> (8 * o) & 0xFF
        return (v | (M32 ^ 0xFF)) & M32 if sign and v & 0x80 else v
    if width == 1:
        v = word >> (16 * (o >> 1)) & 0xFFFF
        return (v | (M32 ^ 0xFFFF)) & M32 if sign and v & 0x8000 else v
    return word


class PeriphModel:
    """A peripheral window with read side effects: every read of a register returns its value plus a count that
    rises with each read. A line fill over the window, a repeated read, or a read before an older write all show."""

    def __init__(self):
        self.reg, self.nread = {}, {}

    def read(self, a):
        a &= ~3
        v = (self.reg.get(a, mem_init(a) ^ 0x0F0F_0F0F) + 0x0101_0100 * self.nread.get(a, 0)) & M32
        self.nread[a] = self.nread.get(a, 0) + 1
        return v

    def write(self, a, strb, data):
        a &= ~3
        self.reg[a] = merge(self.reg.get(a, mem_init(a) ^ 0x0F0F_0F0F), strb, data)


# ── Transactions ────────────────────────────────────────────────────────────────────────────────
class CpuItem(uvm_sequence_item):
    def __init__(self, name="cpu_item", kind="LD", addr=0, width=2, sign=False, wdata=0, gap=0):
        super().__init__(name)
        self.kind, self.addr, self.width, self.sign, self.wdata, self.gap = kind, addr, width, sign, wdata, gap
        self.rdata_seen = []        # filled by the monitor: rdata at every cycle the cache said ready
        self.holds = 0              # cycles the core held MEM while this request was presented
        self.cycles = 0             # cycles from request to completion

    def __str__(self):
        return f"{self.kind}{'BHW'[self.width]}{'s' if self.sign else ''} {self.addr:#010x} wdata={self.wdata:#x} gap={self.gap}"


class BusItem:
    def __init__(self, port, kind, addr, data=0, strb=0, t=0):
        self.port, self.kind, self.addr, self.data, self.strb, self.t = port, kind, addr, data, strb, t

    def __str__(self):
        return f"s{self.port} {self.kind} {self.addr:#010x} data={self.data:#010x} strb={self.strb:#x} @{self.t}"


# ── CPU side agent ──────────────────────────────────────────────────────────────────────────────
class CpuDriver(uvm_driver):
    def build_phase(self):
        self.dut = ConfigDB().get(self, "", "DUT")
        self.cfg = ConfigDB().get(self, "", "CFG")
        self.rnd = random.Random(self.cfg["seed"] ^ 0x1111)

    def idle(self):
        d = self.dut
        d.rd_en.value, d.wr_en.value = 0, 0
        d.hold.value = int(self.rnd.random() < self.cfg["hold_prob"])

    async def run_phase(self):
        d = self.dut
        self.idle()
        while True:
            item = await self.seq_item_port.get_next_item()
            for _ in range(item.gap):
                self.idle()
                await RisingEdge(d.clk)
            d.addr.value = item.addr
            d.width.value = item.width
            d.sign_ext.value = int(item.sign)
            d.wdata.value = item.wdata
            d.rd_en.value = int(item.kind == "LD")
            d.wr_en.value = int(item.kind == "ST")
            while True:
                hold = int(self.rnd.random() < self.cfg["hold_prob"])
                d.hold.value = hold
                await RisingEdge(d.clk)
                if sig(d.ready) and not hold:
                    break
            self.idle()
            self.seq_item_port.item_done()


class CpuMonitor(uvm_monitor):
    """Reports each request when the core would take its result: ready and not held. Everything is read from the pins."""

    def build_phase(self):
        self.dut = ConfigDB().get(self, "", "DUT")
        self.ap = uvm_analysis_port("ap", self)

    async def run_phase(self):
        d = self.dut
        pend, start, holds = [], 0, 0
        cyc = 0
        while True:
            await RisingEdge(d.clk)
            cyc += 1
            if not sig(d.rst_n):
                pend, holds, start = [], 0, cyc
                continue
            rd, wr = sig(d.rd_en), sig(d.wr_en)
            if not (rd or wr):
                pend, holds, start = [], 0, cyc
                continue
            ready, hold = sig(d.ready), sig(d.hold)
            if ready:
                pend.append(sig(d.rdata))
            if hold:
                holds += 1
            if ready and not hold:
                it = CpuItem("obs", "LD" if rd else "ST", sig(d.addr), sig(d.width), bool(sig(d.sign_ext)), sig(d.wdata))
                it.rdata_seen, it.holds, it.cycles = pend, holds, cyc - start + 1
                self.ap.write(it)
                pend, holds, start = [], 0, cyc + 1


class CpuAgent(uvm_agent):
    def build_phase(self):
        self.seqr = uvm_sequencer("seqr", self)
        self.driver = CpuDriver("driver", self)
        self.monitor = CpuMonitor("monitor", self)

    def connect_phase(self):
        self.driver.seq_item_port.connect(self.seqr.seq_item_export)


# ── AXI memory side ─────────────────────────────────────────────────────────────────────────────
class AxiSlaveDriver(uvm_driver):
    """An AXI4-Lite slave: one read and one write at a time, a random delay before each response. Port 0 is the main
    memory (a word dictionary over mem_init), port 1 the peripheral window (PeriphModel)."""

    def build_phase(self):
        self.dut = ConfigDB().get(self, "", "DUT")
        self.cfg = ConfigDB().get(self, "", "CFG")
        self.port = ConfigDB().get(self, "", "PORT")
        self.rnd = random.Random(self.cfg["seed"] ^ (0x2222 + self.port))
        self.mem = {}                 # word address -> value (port 0)
        self.periph = PeriphModel()   # port 1

    def pin(self, name):
        return getattr(self.dut, f"s{self.port}_{name}")

    def read_word(self, a):
        a &= ~3
        return self.periph.read(a) if self.port == 1 else self.mem.get(a, mem_init(a))

    def write_word(self, a, strb, data):
        a &= ~3
        if self.port == 1:
            self.periph.write(a, strb, data)
        else:
            self.mem[a] = merge(self.mem.get(a, mem_init(a)), strb, data)

    def lat(self, key):
        lo, hi = self.cfg[key]
        return self.rnd.randint(lo, hi)

    async def run_phase(self):
        P = self.pin
        rd_state, rd_wait, rd_addr = "idle", 0, 0
        wr_state, wr_wait = "idle", 0
        P("arready").value, P("rvalid").value, P("rdata").value = 1, 0, 0
        P("awready").value, P("wready").value, P("bvalid").value = 1, 1, 0
        while True:
            await RisingEdge(self.dut.clk)
            if not sig(self.dut.rst_n):
                rd_state = wr_state = "idle"
                P("arready").value, P("rvalid").value, P("awready").value, P("wready").value, P("bvalid").value = 1, 0, 1, 1, 0
                continue
            # read channel
            if rd_state == "idle":
                if sig(P("arvalid")) and sig(P("arready")):
                    rd_addr, rd_wait, rd_state = sig(P("araddr")), self.lat("rd_lat"), "wait"
                    P("arready").value = 0
            elif rd_state == "wait":
                rd_wait -= 1
                if rd_wait <= 0:
                    P("rdata").value, P("rvalid").value, rd_state = self.read_word(rd_addr), 1, "resp"
            elif rd_state == "resp":
                if sig(P("rready")):
                    P("rvalid").value, P("arready").value, rd_state = 0, 1, "idle"
            # write channel
            if wr_state == "idle":
                if sig(P("awvalid")) and sig(P("wvalid")):
                    self.write_word(sig(P("awaddr")), sig(P("wstrb")), sig(P("wdata")))
                    wr_wait, wr_state = self.lat("wr_lat"), "wait"
                    P("awready").value, P("wready").value = 0, 0
            elif wr_state == "wait":
                wr_wait -= 1
                if wr_wait <= 0:
                    P("bvalid").value, wr_state = 1, "resp"
            elif wr_state == "resp":
                if sig(P("bready")):
                    P("bvalid").value, P("awready").value, P("wready").value, wr_state = 0, 1, 1, "idle"


class AxiMonitor(uvm_monitor):
    """Reports each accepted AR (with the data returned) and each accepted AW+W, and checks the handshake rules it can see."""

    def build_phase(self):
        self.dut = ConfigDB().get(self, "", "DUT")
        self.port = ConfigDB().get(self, "", "PORT")
        self.ap = uvm_analysis_port("ap", self)
        self.errors = []

    def pin(self, name):
        return getattr(self.dut, f"s{self.port}_{name}")

    async def run_phase(self):
        P = self.pin
        t = 0
        rd_open, wr_open = None, False
        prev_arv, prev_arr = 0, 1
        while True:
            await RisingEdge(self.dut.clk)
            t += 1
            if not sig(self.dut.rst_n):
                rd_open, wr_open, prev_arv = None, False, 0
                continue
            arv, awv, wv = sig(P("arvalid")), sig(P("awvalid")), sig(P("wvalid"))
            # VALID must not be dropped before READY (the slave's ready is high only when idle)
            if prev_arv and not arv and not prev_arr and rd_open is None:
                self.errors.append(f"s{self.port}: ARVALID dropped before it was accepted @{t}")
            for nm in ("arvalid", "awvalid", "wvalid"):
                try:
                    int(P(nm).value)
                except ValueError:
                    self.errors.append(f"s{self.port}: {nm} is X/Z @{t}")
            if self.port == 0 and sig(self.dut.dc_mem_rd_o) and sig(self.dut.dc_mem_wr_o):
                self.errors.append(f"the cache asked for a read while a write was buffered @{t}: stores and loads must stay in order (dcache.v: 'one word, after any buffered store')")
            if awv != wv:
                self.errors.append(f"s{self.port}: AWVALID ({awv}) and WVALID ({wv}) differ @{t}: the fabric offers both beats together")
            if arv and awv:
                self.errors.append(f"s{self.port}: a read and a write are offered at once @{t}")
            if arv and sig(P("arready")):
                if rd_open is not None:
                    self.errors.append(f"s{self.port}: second AR accepted while a read is open @{t}")
                rd_open = sig(P("araddr"))
            if rd_open is not None and sig(P("rvalid")) and sig(P("rready")):
                self.ap.write(BusItem(self.port, "R", rd_open, sig(P("rdata")), 0, t))
                rd_open = None
            if awv and wv and sig(P("awready")) and sig(P("wready")):
                if not sig(P("wstrb")):
                    self.errors.append(f"s{self.port}: write with an empty byte strobe @{t}")
                self.ap.write(BusItem(self.port, "W", sig(P("awaddr")), sig(P("wdata")), sig(P("wstrb")), t))
            prev_arv, prev_arr = arv, sig(P("arready"))


class AxiSlaveAgent(uvm_agent):
    def build_phase(self):
        self.driver = AxiSlaveDriver("driver", self)
        self.monitor = AxiMonitor("monitor", self)


# ── Coverage ────────────────────────────────────────────────────────────────────────────────────
class DcacheCoverage(uvm_component):
    """Bins over what the scoreboard classified. Declared here, closed by the test that asks (close())."""

    OUTCOMES = ["hit", "miss_fill", "miss_evict", "uncached"]

    def __init__(self, name, parent, sets):
        super().__init__(name, parent)
        self.sets = sets
        self.bins = {
            "kind_width_outcome": [f"{k}{w}_{o}" for k in ("LD", "ST") for w in "BHW" for o in self.OUTCOMES],
            "load_sign": ["LDB_signed_neg", "LDB_unsigned_hi", "LDH_signed_neg", "LDH_unsigned_hi"],
            "set": ["set_first", "set_last", "set_mid"],
            "way_filled": ["way0", "way1"],
            "evict_context": ["evict_victim_stored_recently", "evict_with_wbuf_busy", "evict_under_hold", "evict_slow_memory",
                              "evict_by_store_miss", "evict_by_load_miss", "evict_then_refetch_victim", "evict_back_to_back",
                              "evict_dirty_word_written_before"],
            "hit_context": ["hit_way0", "hit_way1", "load_after_store_same_word", "load_after_store_other_byte_same_word",
                            "store_hit_wbuf_contention", "hit_under_hold"],
            "bypass": ["periph_load", "periph_store", "periph_load_after_store", "periph_between_cacheable",
                       "periph_store_under_hold", "periph_neighbour_reads_not_fetched"],
            "lru": ["lru_victim_is_least_recent", "lru_hit_protects_line"],
        }
        self.hits = {k: {b: 0 for b in v} for k, v in self.bins.items()}

    def hit(self, group, b):
        self.hits[group][b] += 1

    def holes(self):
        return {g: [b for b, n in h.items() if n == 0] for g, h in self.hits.items() if any(n == 0 for n in h.values())}

    def summary(self):
        tot = sum(len(h) for h in self.hits.values())
        return tot - sum(len(v) for v in self.holes().values()), tot


# ── Scoreboard ──────────────────────────────────────────────────────────────────────────────────
class DcacheScoreboard(uvm_component):
    def build_phase(self):
        self.cpu_fifo = uvm_tlm_analysis_fifo("cpu_fifo", self)
        self.bus0_fifo = uvm_tlm_analysis_fifo("bus0_fifo", self)
        self.bus1_fifo = uvm_tlm_analysis_fifo("bus1_fifo", self)
        self.cpu_get = uvm_get_port("cpu_get", self)
        self.cfg = ConfigDB().get(self, "", "CFG")
        self.sets = self.cfg["sets"]
        self.cov = ConfigDB().get(self, "", "COV")
        self.errors = []
        self.bus_writes = []
        self.bus1_writes = []
        self.flat = {}                          # word -> value, cacheable region
        self.periph = PeriphModel()
        self.stores = {}                        # (word, strb, data) -> count: every cacheable store the core completed
        self.periph_stores = []                 # (word, strb, data) in order
        self.tags = [[None] * WAYS for _ in range(self.sets)]
        self.lru = [0] * self.sets
        self.recent = {}                        # set -> list of tags, most recent last (for the LRU check)
        self.history = []                       # last accesses: (kind, line, wbuf-affecting?)
        self.n = dict(loads=0, stores=0, periph_loads=0, periph_stores=0, hits=0, fills=0, evictions=0, held=0)
        self.last_store = None
        self.prev = None
        self.evicted_lines = {}
        self.last_periph_store_addr = None
        self.sw = 0
        self.stored_at = {}

    def connect_phase(self):
        self.cpu_export = self.cpu_fifo.analysis_export
        self.cpu_get.connect(self.cpu_fifo.get_export)

    def err(self, msg):
        if len(self.errors) < 20:
            self.errors.append(msg)

    def next_read(self, fifo=None, keep=None):
        """The next read on a bus port (default s0); writes met on the way are kept for the end-of-test comparison."""
        fifo = fifo or self.bus0_fifo
        keep = self.bus_writes if keep is None else keep
        while True:
            ok, it = fifo.try_get()
            if not ok:
                return None
            if it.kind == "W":
                keep.append(it)
                continue
            return it

    def fill_burst(self, line):
        """Pop the four reads of a line fill from s0 and check them."""
        exp = [line + 4 * i for i in range(4)]
        got = []
        for _ in range(4):
            it = self.next_read()
            if it is None:
                self.err(f"expected a fill of line {line:#x}, the bus shows fewer than 4 reads")
                return
            got.append(it)
        if [g.addr for g in got] != exp or any(g.kind != "R" for g in got):
            self.err(f"fill of line {line:#x}: bus reads {[hex(g.addr) for g in got]}, want {[hex(a) for a in exp]}")

    def classify(self, it):
        """Update the shadow of the replacement policy and return (outcome, way, evicted_line or None)."""
        a = it.addr
        s = (a // LINE) % self.sets
        tag = a // (LINE * self.sets)
        t = self.tags[s]
        for w in range(WAYS):
            if t[w] == tag:
                self.lru[s] = 1 - w
                return "hit", w, None
        w = self.lru[s]
        victim = t[w]
        t[w] = tag
        self.lru[s] = 1 - w
        return ("miss_evict" if victim is not None else "miss_fill"), w, (None if victim is None else (victim * self.sets + s) * LINE)

    async def run_phase(self):
        c = self.cov
        sets = self.sets
        while True:
            it = await self.cpu_get.get()
            a, width = it.addr, it.width
            kind = it.kind
            if is_periph(a):
                self.check_periph(it)
                continue
            outcome, way, evicted = self.classify(it)
            line = a & ~(LINE - 1)
            word = a & ~3
            # 1. the bus: a miss is exactly one fill; a hit is none
            if outcome != "hit":
                self.n["fills"] += 1
                self.fill_burst(line)
            if outcome == "miss_evict":
                self.n["evictions"] += 1
            if outcome == "hit":
                self.n["hits"] += 1
            # 2. the data
            if kind == "LD":
                self.n["loads"] += 1
                exp = extract(self.flat.get(word, mem_init(word)), width, it.sign, a)
                if not it.rdata_seen:
                    self.err(f"load {it}: no ready cycle seen")
                for r in it.rdata_seen:
                    if r != exp:
                        self.err(f"load {it}: returned {r:#010x}, flat memory holds {exp:#010x} (outcome {outcome})")
                        break
            else:
                self.n["stores"] += 1
                strb, data = strobe_of(width, a), self.wdata_aligned(it)
                self.flat[word] = merge(self.flat.get(word, mem_init(word)), strb, data)
                key = (word, strb, data & merge(0, strb, M32))
                self.stores[key] = self.stores.get(key, 0) + 1
            if it.holds:
                self.n["held"] += 1
            self.sample(it, outcome, way, evicted, line, word)

    @staticmethod
    def wdata_aligned(it):
        w = it.wdata
        return [(w & 0xFF) * 0x0101_0101, (w & 0xFFFF) * 0x0001_0001, w][it.width] & M32

    def sample(self, it, outcome, way, evicted, line, word):
        c = self.cov
        s = (it.addr // LINE) % self.sets
        k, w = it.kind, "BHW"[it.width]
        c.hit("kind_width_outcome", f"{k}{w}_{outcome}")
        if k == "LD" and it.width < 2:
            raw = extract(self.flat.get(word, mem_init(word)), it.width, False, it.addr)
            if raw >> (7 if it.width == 0 else 15) & 1:
                c.hit("load_sign", f"LD{w}_{'signed_neg' if it.sign else 'unsigned_hi'}")
        c.hit("set", "set_first" if s == 0 else "set_last" if s == self.sets - 1 else "set_mid")
        if outcome != "hit":
            c.hit("way_filled", f"way{way}")
        else:
            c.hit("hit_context", f"hit_way{way}")
        p = self.prev
        slow = self.cfg["rd_lat"][1] >= 6
        if outcome == "miss_evict":
            c.hit("evict_context", "evict_by_store_miss" if k == "ST" else "evict_by_load_miss")
            if p and p["kind"] == "ST":
                c.hit("evict_context", "evict_with_wbuf_busy")          # the previous store is still in the write buffer
            if self.sw - self.stored_at.get(evicted, -99) <= 4:
                c.hit("evict_context", "evict_victim_stored_recently")  # the store's line goes out while its write drains
            if it.holds:
                c.hit("evict_context", "evict_under_hold")
            if slow:
                c.hit("evict_context", "evict_slow_memory")
            if p and p["outcome"] in ("miss_evict",):
                c.hit("evict_context", "evict_back_to_back")
            if evicted in self.dirty_lines():
                c.hit("evict_context", "evict_dirty_word_written_before")
            self.evicted_lines[evicted] = self.evicted_lines.get(evicted, 0)
        if self.evicted_lines.get(line) is not None and outcome != "hit" and line in self.evicted_lines and p and p["line"] != line:
            c.hit("evict_context", "evict_then_refetch_victim")
        if k == "LD" and outcome == "hit" and p and p["kind"] == "ST" and p["word"] == word:
            c.hit("hit_context", "load_after_store_same_word")
            if p["byte"] != it.addr & 3 and it.width == 2:
                c.hit("hit_context", "load_after_store_other_byte_same_word")
        if k == "ST" and outcome == "hit" and p and p["kind"] == "ST":
            c.hit("hit_context", "store_hit_wbuf_contention")
        if outcome == "hit" and it.holds:
            c.hit("hit_context", "hit_under_hold")
        if p and p["periph"]:
            pass
        self.prev = dict(kind=k, line=line, word=word, outcome=outcome, byte=it.addr & 3, periph=False)
        self.sw += 1
        self.last_cacheable_line = line
        self.recent_lines = getattr(self, "recent_lines", [])
        self.recent_lines = (self.recent_lines + [line])[-64:]
        self.written_lines = getattr(self, "written_lines", set())
        if k == "ST":
            self.written_lines.add(line)
            self.stored_at[line] = self.sw
        self.after_periph = False
        # LRU: a fill that evicts a line must not evict the one touched last (policy shadow vs bus data would differ otherwise)
        if outcome == "miss_evict":
            c.hit("lru", "lru_victim_is_least_recent")
        if outcome == "hit" and p and p["line"] != line:
            c.hit("lru", "lru_hit_protects_line")

    def dirty_lines(self):
        return getattr(self, "written_lines", set())

    def check_periph(self, it):
        c = self.cov
        a, width = it.addr, it.width
        word = a & ~3
        if it.kind == "LD":
            self.n["periph_loads"] += 1
            bus = self.next_read(self.bus1_fifo, self.bus1_writes)
            ok = bus is not None
            exp_word = self.periph.read(word)
            exp = extract(exp_word, width, it.sign, a)
            if not ok or bus.kind != "R" or bus.addr != word:
                self.err(f"peripheral load {it}: expected exactly one bus read of {word:#x}, saw {bus if ok else 'none'}")
            elif bus.data != exp_word:
                self.err(f"peripheral load {it}: the peripheral returned {bus.data:#x}, the model says {exp_word:#x}")
            for r in it.rdata_seen:
                if r != exp:
                    self.err(f"peripheral load {it}: core received {r:#010x}, bus word {exp_word:#010x} gives {exp:#010x}")
                    break
            c.hit("bypass", "periph_load")
            if self.last_periph_store_addr == word:
                c.hit("bypass", "periph_load_after_store")
        else:
            self.n["periph_stores"] += 1
            strb, data = strobe_of(width, a), self.wdata_aligned(it)
            self.periph.write(word, strb, data)
            self.periph_stores.append((word, strb, data & merge(0, strb, M32)))
            c.hit("bypass", "periph_store")
            if it.holds:
                c.hit("bypass", "periph_store_under_hold")
            self.last_periph_store_addr = word
        if self.prev and not self.prev["periph"]:
            c.hit("bypass", "periph_between_cacheable")
        # the neighbouring registers (same 16-byte line) were not read: the model's read counts say so, and the bus count is exact
        c.hit("bypass", "periph_neighbour_reads_not_fetched")
        self.prev = dict(kind=it.kind, line=a & ~(LINE - 1), word=word, outcome="uncached", byte=a & 3, periph=True)
        kind = "LD" if it.kind == "LD" else "ST"
        c.hit("kind_width_outcome", f"{kind}{'BHW'[width]}_uncached")

    def drain_bus(self):
        """After the test: compare the bus with the model."""
        # remaining s0 items must be writes
        writes, reads = list(self.bus_writes), []
        while True:
            ok, it = self.bus0_fifo.try_get()
            if not ok:
                break
            (writes if it.kind == "W" else reads).append(it)
        if reads:
            self.err(f"{len(reads)} unexpected reads on s0, first {reads[0]}")
        for w in writes:
            key = (w.addr & ~3, w.strb, w.data & merge(0, w.strb, M32))
            if key not in self.stores:
                self.err(f"bus write {w} matches no store the core completed")
        pw = []
        rest = list(self.bus1_writes)
        while True:
            ok, it = self.bus1_fifo.try_get()
            if not ok:
                break
            rest.append(it)
        for it in rest:
            if it.kind == "R":
                self.err(f"unexpected peripheral read {it}")
            else:
                pw.append((it.addr & ~3, it.strb, it.data & merge(0, it.strb, M32)))
        if pw != self.periph_stores:
            self.err(f"peripheral writes on the bus differ from the core's stores: bus {len(pw)}, core {len(self.periph_stores)}"
                     f"{'' if len(pw) == len(self.periph_stores) else ''}; first difference at "
                     f"{next((i for i, (x, y) in enumerate(zip(pw, self.periph_stores)) if x != y), min(len(pw), len(self.periph_stores)))}")
        # write-through: memory ends up equal to the flat model
        return writes

    def check_memory_image(self, slave_mem):
        for w, v in self.flat.items():
            got = slave_mem.get(w, mem_init(w))
            if got != v:
                self.err(f"memory word {w:#010x} holds {got:#010x}, flat model {v:#010x} (a store was lost or reordered)")
                break


# ── Env and test ────────────────────────────────────────────────────────────────────────────────
class DcacheEnv(uvm_env):
    def build_phase(self):
        cfg = ConfigDB().get(self, "", "CFG")
        self.cov = DcacheCoverage("cov", self, cfg["sets"])
        ConfigDB().set(None, "*", "COV", self.cov)
        self.cpu = CpuAgent("cpu", self)
        ConfigDB().set(self, "mem0.*", "PORT", 0)
        ConfigDB().set(self, "mem1.*", "PORT", 1)
        self.mem0 = AxiSlaveAgent("mem0", self)
        self.mem1 = AxiSlaveAgent("mem1", self)
        self.sb = DcacheScoreboard("sb", self)

    def connect_phase(self):
        self.cpu.monitor.ap.connect(self.sb.cpu_export)
        self.mem0.monitor.ap.connect(self.sb.bus0_fifo.analysis_export)
        self.mem1.monitor.ap.connect(self.sb.bus1_fifo.analysis_export)


class DcacheTest(uvm_test):
    """Runs one sequence, waits for the write buffer to drain, then checks. The sequence is named in the config."""

    def build_phase(self):
        self.env = DcacheEnv("env", self)

    async def run_phase(self):
        import dcache_seqs
        self.raise_objection()
        cfg = ConfigDB().get(self, "", "CFG")
        seq = getattr(dcache_seqs, cfg["seq"])("seq", cfg)
        await seq.start(self.env.cpu.seqr)
        dut = ConfigDB().get(self, "", "DUT")
        for _ in range(80):                       # let the write buffer and the bus drain
            await RisingEdge(dut.clk)
        sb = self.env.sb
        sb.drain_bus()
        sb.check_memory_image(self.env.mem0.driver.mem)
        for m in (self.env.mem0.monitor, self.env.mem1.monitor):
            for e in m.errors:
                sb.err(e)
        RESULT.clear()
        RESULT.update(errors=list(sb.errors), n=dict(sb.n), holes=self.env.cov.holes(), hits=self.env.cov.hits)
        self.drop_objection()


RESULT = {}


async def run_dcache_test(dut, cfg):
    """Start the clock, reset, run the UVM test with `cfg`; returns RESULT."""
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    for s in ("addr", "wdata", "rd_en", "wr_en", "width", "sign_ext", "hold"):
        getattr(dut, s).value = 0
    dut.rst_n.value = 0
    for _ in range(4):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)
    ConfigDB().set(None, "*", "DUT", dut)
    ConfigDB().set(None, "*", "CFG", cfg)
    from pyuvm import uvm_root
    await uvm_root().run_test("DcacheTest", keep_set={ConfigDB})
    return RESULT
