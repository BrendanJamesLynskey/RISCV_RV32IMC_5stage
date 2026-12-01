#!/usr/bin/env python3
"""board_reply_loss.py — how often a harness reply is lost on the STFT build, and why (REQ-TH-11, doc/test_harness.md).

    tests/harness/board_reply_loss.py [--port P] [--reads 300]

For each baud (115200, then 1 Mbaud) send N ID reads with one attempt each and count: replies received intact; frames the harness executed
(FRAMES_OK, so the lost replies were sent and damaged, or the request never arrived); REPLY_DROPPED (the harness gave up listening: 50 ms
of busy line); bad-CRC and abandoned frames (a damaged request). Needs a HARNESS_EN=1 STFT bitstream with the stream running."""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "board", "harness"))
sys.path.insert(0, os.path.join(ROOT, "board", "soak"))
import harness  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("--port", default=harness.kem.DEFAULT_PORT)
ap.add_argument("--reads", type=int, default=300)
a = ap.parse_args()
for baud in (115200, 1_000_000):
    p = harness.open_port("board", a.port, baud=baud)
    p.stream = False
    h = harness.Harness(p, tries=1, reply_timeout=0.1)          # one attempt each: count the losses
    h2 = harness.Harness(p, tries=12, reply_timeout=0.15)
    ok0 = h2.read("FRAMES_OK")                          # the value before the loop (this read's own frame counts after it is read)
    r0 = h2.retries
    ok = lost = 0
    for _ in range(a.reads):
        try:
            ok += h.read("ID") == harness.ID_VALUE
        except harness.NoHarness:
            lost += 1
    ok1 = h2.read("FRAMES_OK")
    extra = h2.retries - r0                             # retries of the counter read itself also executed
    st = h2.read("STATUS")
    c1 = h2.counters()
    # the client as the tests use it (12 tries, 0.15 s a try): attempts needed per read
    import collections
    hist, fails = collections.Counter(), 0
    for _ in range(a.reads):
        try:
            h2.read("ID")
            hist[h2.attempts] += 1
        except harness.NoHarness:
            fails += 1
    p.close()
    sent = a.reads
    ex = ok1 - ok0 - 1 - extra                          # the loop's reads the harness executed (minus the first FRAMES_OK read itself)
    print(f"{baud:>8} baud: {sent} reads, {ok} answered intact, {lost} without a reply ({100*lost/sent:.1f} %); harness executed {ex} of {sent}, "
          f"REPLY_DROPPED {(st >> 4) & 1}, bad_crc {c1['bad_crc']}, abandoned {c1['aborted']}, "
          f"false triggers {c1['false_triggers']}")
    print(f"           with up to 12 tries per read: {a.reads} reads, attempts needed {dict(sorted(hist.items()))}, {fails} never answered, "
          f"{sum(v for k, v in hist.items() if k <= 3)} answered within 3 attempts")
