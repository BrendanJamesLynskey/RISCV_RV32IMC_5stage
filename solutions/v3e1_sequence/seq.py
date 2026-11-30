"""Exercise 1 of doc/verification/03-cocotb-pyuvm.md: write a sequence.

Write `PingPongSeq`, a uvm_sequence for the D-cache environment. It hammers one cache set with THREE lines that
map to it (the cache is two-way, so the third line always evicts the least recently used of the other two).
`body()` must issue, in this order, `rounds` times: a store to line A, a load of line B, a load of line C,
then a load of line A. All four go to word 0 of their line, full width, `gap=0` (back to back). Build the
addresses with `self.addr(set_, tag, word)`; use set 0 and tags 0, 1 and 2 for A, B and C.

Self.issue(kind, addr, width, ...) is the helper that does start_item / finish_item for you.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tests" / "pyuvm"))
from dcache_seqs import DcacheSeq  # noqa: E402


class PingPongSeq(DcacheSeq):
    async def body(self):
        rounds = self.n
        for _ in range(rounds):
            a, b, c = (self.addr(0, t, 0) for t in (0, 1, 2))
            await self.issue("ST", a, 2, gap=0)
            await self.issue("LD", b, 2, gap=0)
            await self.issue("LD", c, 2, gap=0)
            await self.issue("LD", a, 2, gap=0)
