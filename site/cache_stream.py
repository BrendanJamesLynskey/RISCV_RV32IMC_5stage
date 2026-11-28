#!/usr/bin/env python3
"""A window of the instruction-fetch stream of the DSP benchmark (the access log
the testbench writes with +cachelog=, see tests/bench/cache_sweep.sh), with each
access's outcome in a 512-byte, 16-byte-line cache of 1, 2 and 4 ways, classified
as compulsory, capacity or conflict by tests/bench/cache_model.py (H&P App. B.3).
Usage: cache_stream.py <dsp.log>   Writes site/data/cache_stream.json."""
import json, os, sys
SITE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(SITE), "tests", "bench"))
import cache_model as m

PREFIX, WIN, SIZE, LINE = 60000, 400, 512, 16


def outcome(stream, ways):
    """0 hit, 1 compulsory, 2 capacity, 3 conflict, for every access."""
    code = [0] * len(stream)
    comp, cap, conf = m.classify(stream, SIZE, ways, LINE)
    for k, lst in ((1, comp), (2, cap), (3, conf)):
        for i in lst:
            code[i] = k
    return code


def state_at(stream, ways, upto):
    """LRU contents (line numbers, least recent first) of every set before access `upto`."""
    sets = SIZE // (ways * LINE)
    st = [[] for _ in range(sets)]
    for a in stream[:upto]:
        ln = a >> 4
        q = st[ln % sets]
        if ln in q:
            q.remove(ln)
        elif len(q) >= ways:
            del q[0]
        q.append(ln)
    return st


def main():
    acc, _, _, _ = m.read(sys.argv[1])
    s = acc["I"][:PREFIX]
    codes = {w: outcome(s, w) for w in (1, 2, 4)}
    # the window with the most conflict misses in the direct-mapped cache
    best = max(range(0, len(s) - WIN, 20), key=lambda a: sum(1 for c in codes[1][a:a + WIN] if c == 3))
    out = {"source": "DSP benchmark (tests/bench/dsp.elf) instruction fetches", "size": SIZE, "line": LINE, "start": best,
           "addrs": [a >> 4 for a in s[best:best + WIN]], "ways": {str(w): codes[w][best:best + WIN] for w in (1, 2, 4)},
           "init": {str(w): state_at(s, w, best) for w in (1, 2, 4)}}
    json.dump(out, open(os.path.join(SITE, "data", "cache_stream.json"), "w"), separators=(",", ":"))
    print("window", best, {w: [c.count(k) for k in (1, 2, 3)] for w, c in out["ways"].items()})


if __name__ == "__main__":
    main()
