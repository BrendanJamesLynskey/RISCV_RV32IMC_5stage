"""Sequences for the D-cache env. Each one is a uvm_sequence: body() creates items and hands them to the driver
through start_item/finish_item. Randomness is a seeded random.Random, so a failing run reruns from its seed."""
import random

from pyuvm import uvm_sequence

from dcache_env import CpuItem, LINE, M32, PERIPH, WAYS

BASE = 0x1000_0000
ALT = 0x0000_4000          # the firmware data area, also cacheable


class DcacheSeq(uvm_sequence):
    def __init__(self, name, cfg):
        super().__init__(name)
        self.cfg = cfg
        self.rnd = random.Random(cfg["seed"])
        self.sets = cfg["sets"]
        self.n = cfg["n"]

    async def issue(self, kind, addr, width=2, sign=False, wdata=None, gap=None):
        r = self.rnd
        item = CpuItem("it", kind, addr, width, sign, r.getrandbits(32) if wdata is None else wdata,
                       (r.choice([0, 0, 0, 0, 1, 2, 5]) if gap is None else gap))
        await self.start_item(item)
        await self.finish_item(item)

    def addr(self, set_, tag, word=0, byte=0, base=BASE):
        """An address in cache set `set_` with tag number `tag` (different tags in one set conflict)."""
        return base + (tag * self.sets + set_) * LINE + word * 4 + byte

    def aligned(self, a, width):
        return a & ~((1 << width) - 1)

    def width(self):
        return self.rnd.choice([0, 1, 2, 2, 2])

    async def one_access(self, a, store_bias=0.4):
        w = self.width()
        a = self.aligned(a, w)
        if self.rnd.random() < store_bias:
            await self.issue("ST", a, w)
        else:
            await self.issue("LD", a, w, sign=self.rnd.random() < .5)


class RandomMixSeq(DcacheSeq):
    """Loads and stores of every width over a working set a few lines larger than the cache's reach, with locality."""

    async def body(self):
        r = self.rnd
        lines = [self.addr(r.randrange(self.sets), r.randrange(WAYS + 3), 0) for _ in range(self.sets * WAYS * 2)]
        hot = lines[:6]
        for _ in range(self.n):
            line = r.choice(hot) if r.random() < .55 else r.choice(lines)
            if r.random() < .1:
                hot[r.randrange(len(hot))] = r.choice(lines)
            await self.one_access(line + r.randrange(0, LINE), store_bias=.35)


class EvictionStormSeq(DcacheSeq):
    """More conflicting lines than ways in each of a few sets, so nearly every access evicts. The patterns that matter:
    a store immediately followed by a miss that evicts the stored line (the write buffer is still draining), a refetch of
    the line just evicted (it must hold the stored data), byte stores into several words then a word load."""

    async def body(self):
        r = self.rnd
        hot_sets = sorted({0, self.sets - 1, r.randrange(self.sets)})
        for _ in range(self.n // 8 + 1):
            s = r.choice(hot_sets)
            tags = r.sample(range(WAYS + 3), WAYS + 2)       # four lines in a two-way set
            a, b, c, d = (self.addr(s, t, r.randrange(4)) for t in tags)
            pattern = r.randrange(5)
            if pattern == 0:     # store, evict it with two other lines, read it back
                await self.issue("ST", a, 2, gap=0)
                await self.issue("LD", b, 2, gap=0)
                await self.issue("LD", c, 2, gap=0)
                await self.issue("LD", a, 2, gap=0)
            elif pattern == 1:   # store misses that evict, back to back
                for x in (a, b, c, d, a, b):
                    await self.issue("ST", x, 2, gap=0)
                await self.issue("LD", c, 2)
            elif pattern == 2:   # partial stores into one line, evict, load words and bytes
                for bt in range(4):
                    await self.issue("ST", a + (bt & 3) % 4 * 0 + (bt % 4), 0)
                await self.issue("LD", b, 2); await self.issue("LD", c, 2)
                await self.issue("LD", a, 2); await self.issue("LD", a + 1, 0, sign=True)
            elif pattern == 3:   # ping-pong over three lines in a two-way set: the policy's worst case
                for _ in range(6):
                    for x in (a, b, c):
                        await self.one_access(x, store_bias=.3)
            else:
                for x in (a, b, c, d):
                    await self.one_access(x + r.choice([0, 4, 8, 12]), store_bias=.5)


class BypassSeq(DcacheSeq):
    """The peripheral window (addr[31:28] == 2): loads and stores that must not allocate or fetch neighbours, mixed with
    cacheable accesses. A line fill over this window would read the neighbouring registers and change their counts."""

    async def body(self):
        r = self.rnd
        regs = [PERIPH + 0x100 + 4 * i for i in range(8)] + [PERIPH + 0x200, PERIPH + 0x204]
        for _ in range(self.n):
            k = r.random()
            if k < .5:
                a = r.choice(regs)
                w = self.width()
                a = self.aligned(a + r.randrange(4), w)
                if r.random() < .4:
                    await self.issue("ST", a, w)
                    if r.random() < .5:
                        await self.issue("LD", a, w, sign=r.random() < .5)
                else:
                    await self.issue("LD", a, w, sign=r.random() < .5)
            else:
                await self.one_access(self.addr(r.randrange(self.sets), r.randrange(WAYS + 1), r.randrange(4)), .4)


class StoreLoadSeq(DcacheSeq):
    """Read-after-write on the same word at every width and offset, hit and miss."""

    async def body(self):
        r = self.rnd
        for _ in range(self.n // 3 + 1):
            a = self.addr(r.randrange(self.sets), r.randrange(WAYS + 2), r.randrange(4))
            sw = self.width()
            await self.issue("ST", self.aligned(a + r.randrange(4), sw), sw, gap=0)
            lw = self.width()
            await self.issue("LD", self.aligned(a + r.randrange(4), lw), lw, sign=r.random() < .5, gap=0)
            await self.issue("LD", a, 2)


class FirmwareAreaSeq(DcacheSeq):
    """Addresses below 0x1000_0000 (the firmware data area, 0x4000), cacheable like the rest."""

    async def body(self):
        r = self.rnd
        for _ in range(self.n):
            await self.one_access(self.addr(r.randrange(self.sets), r.randrange(WAYS + 1), r.randrange(4), base=ALT), .4)


class RegressionSeq(DcacheSeq):
    """A virtual sequence: the others, in a random order, on the one CPU sequencer."""

    async def body(self):
        r = self.rnd
        subs = [RandomMixSeq, EvictionStormSeq, BypassSeq, StoreLoadSeq, FirmwareAreaSeq]
        for i in range(6):
            cls = r.choice(subs)
            sub_cfg = dict(self.cfg, seed=r.getrandbits(30), n=max(20, self.n // 4))
            await cls(f"sub{i}", sub_cfg).start(self.sequencer)
