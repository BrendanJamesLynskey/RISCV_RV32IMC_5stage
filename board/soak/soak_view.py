#!/usr/bin/env python3
"""soak_view.py — a live terminal view of a board soak (doc/board_soak.md): tails the soak's JSONL log.

    board/soak/soak_view.py soak.jsonl                      follow a log that soak.py is writing (curses; --plain: scrolling text)
    board/soak/soak_view.py soak.jsonl --once               print one snapshot and stop (also what a pipe or a test gets)
    board/soak/soak_view.py --run -- --port <uart> --count 0 --log soak.jsonl     run soak.py as a child and show it

Shows programs, match / mismatch / hang / error, programs per hour (whole log, and the last 100 programs), instructions, cycles
and interrupts, the per-configuration counts, the performance-counter events per 1000 instructions, and the last failure.
Reads only; the log may be hundreds of thousands of lines. Keys (curses): q quits. On exit it prints one summary line:
    SOAK SUMMARY programs N match N mismatch N hang N error N
"""
import argparse
import collections
import datetime
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
HPM_SHOW = ["load_use", "mul_use", "csr_use", "muldiv_busy", "mispredict_flush", "trap_mret_fencei", "icache_miss_cyc",
            "dcache_miss_cyc", "straddle", "cond_branches", "mispredicts", "icache_stalls", "dcache_stalls"]


def parse_time(s):
    try:
        return datetime.datetime.fromisoformat(s).timestamp()
    except (TypeError, ValueError):
        return None


class State:
    def __init__(self):
        self.n = 0
        self.status = collections.Counter()
        self.configs = {}                      # name -> [programs, not-match]
        self.instret = self.cycles = self.interrupts = 0
        self.hpm = collections.Counter()
        self.t_first = self.t_last = None
        self.recent = collections.deque(maxlen=100)    # record times of the last programs
        self.last_fail = None
        self.last = None
        self.bad_lines = 0

    def add(self, rec):
        self.n += 1
        st = rec.get("status", "error")
        self.status[st] += 1
        c = self.configs.setdefault(rec.get("config", "?"), [0, 0])
        c[0] += 1
        if st != "match":
            c[1] += 1
            self.last_fail = rec
        self.instret += rec.get("instret") or 0
        self.cycles += rec.get("cycles") or 0
        self.interrupts += rec.get("interrupts") or 0
        for k, v in (rec.get("hpm") or {}).items():
            self.hpm[k] += v
        t = parse_time(rec.get("time"))
        if t is not None:
            self.t_first = t if self.t_first is None else self.t_first
            self.t_last = t
            self.recent.append(t)
        self.last = rec

    def rate(self):
        """(programs per hour over the whole log, over the last 100 programs)"""
        whole = recent = None
        if self.t_first is not None and self.t_last and self.t_last > self.t_first and self.n > 1:
            whole = (self.n - 1) / (self.t_last - self.t_first) * 3600
        if len(self.recent) > 1 and self.recent[-1] > self.recent[0]:
            recent = (len(self.recent) - 1) / (self.recent[-1] - self.recent[0]) * 3600
        return whole, recent

    def summary(self):
        s = self.status
        return (f"SOAK SUMMARY programs {self.n} match {s['match']} mismatch {s['mismatch']} hang {s['hang']} error {s['error']}")


class Tail:
    """Reads new complete lines from a growing file; survives a truncated or replaced file."""

    def __init__(self, path):
        self.path, self.pos, self.buf = path, 0, b""

    def read(self):
        try:
            size = os.path.getsize(self.path)
        except OSError:
            return []
        if size < self.pos:
            self.pos, self.buf = 0, b""
        with open(self.path, "rb") as f:
            f.seek(self.pos)
            data = f.read()
            self.pos = f.tell()
        self.buf += data
        *lines, self.buf = self.buf.split(b"\n")
        return lines


def feed(state, lines):
    for ln in lines:
        if not ln.strip():
            continue
        try:
            state.add(json.loads(ln))
        except (ValueError, AttributeError):
            state.bad_lines += 1


def fmt_dur(sec):
    sec = int(sec)
    return f"{sec // 3600}h{sec % 3600 // 60:02d}m{sec % 60:02d}s"


def bar(frac, width=20):
    n = int(round(max(0.0, min(1.0, frac)) * width))
    return "#" * n + "." * (width - n)


def render(st, path, child_tail=(), width=100):
    s = st.status
    whole, recent = st.rate()
    ki = max(1, st.instret) / 1000
    span = (st.t_last - st.t_first) if st.t_first and st.t_last else 0
    verdict = "ALL MATCH" if st.n and st.n == s["match"] else ("NO PROGRAMS YET" if not st.n else "FAILURES SEEN")
    L = [f"BRV32P board soak   {os.path.basename(path)}   {verdict}",
         "-" * min(width, 100),
         f"programs {st.n:>10,}   match {s['match']:>10,}   mismatch {s['mismatch']:>6,}   hang {s['hang']:>5,}   error {s['error']:>5,}",
         f"instructions {st.instret:>16,}   cycles {st.cycles:>17,}   interrupts taken {st.interrupts:>13,}",
         f"programs/hour {('%.0f' % whole) if whole else '-':>8} (whole log)   {('%.0f' % recent) if recent else '-':>8} (last 100)   "
         f"log span {fmt_dur(span)}   last record {datetime.datetime.fromtimestamp(st.t_last).strftime('%H:%M:%S') if st.t_last else '-'}",
         "", "per configuration (programs, not-match)"]
    cfgs = sorted(st.configs.items())
    top = max([v[0] for _, v in cfgs] or [1])
    for name, (n, bad) in cfgs:
        L.append(f"  {name:<8}{n:>10,}  {bar(n / top)}  {bad:>5,} not-match")
    L += ["", "performance-counter events per 1000 retired instructions (the board's own counters, summed over the log)"]
    row = []
    for k in HPM_SHOW:
        row.append(f"{k} {st.hpm[k] / ki:.1f}")
    for i in range(0, len(row), 3):
        L.append("  " + "   ".join(f"{x:<30}" for x in row[i:i + 3]))
    L.append("")
    f = st.last_fail
    if f:
        L.append(f"last failure: seed {f.get('seed')} ({f.get('config')}) {str(f.get('status')).upper()} at {f.get('time')}")
        for d in (f.get("diff") or [])[:3]:
            L.append(f"   {d.get('word')}: expected {d.get('expected')} got {d.get('actual')}")
        if f.get("error"):
            L.append(f"   {f['error']}")
    else:
        L.append("last failure: none")
    if st.last:
        L.append(f"last program: seed {st.last.get('seed')} ({st.last.get('config')}) {st.last.get('status')}, "
                 f"{st.last.get('cycles', 0):,} cycles, {st.last.get('instret', 0):,} instructions")
    if st.bad_lines:
        L.append(f"({st.bad_lines} unreadable log line(s) skipped)")
    if child_tail:
        L += ["", "soak.py says:"] + ["  " + t[:width - 2] for t in child_tail]
    return L


def child_tail(path, n=3):
    try:
        with open(path, "rb") as f:
            f.seek(max(0, os.path.getsize(path) - 4096))
            return [l for l in f.read().decode("latin-1").splitlines() if l.strip()][-n:]
    except OSError:
        return []


def log_arg(argv):
    for i, a in enumerate(argv):
        if a == "--log" and i + 1 < len(argv):
            return argv[i + 1]
    return "soak.jsonl"


def loop_curses(scr, st, tail, proc, outpath, interval):
    import curses
    curses.curs_set(0)
    scr.nodelay(True)
    while True:
        feed(st, tail.read())
        h, w = scr.getmaxyx()
        scr.erase()
        for i, line in enumerate(render(st, tail.path, child_tail(outpath) if proc else (), w)[:h - 1]):
            scr.addnstr(i, 0, line, w - 1)
        scr.addnstr(h - 1, 0, "q: quit" + ("  (the soak keeps running only while this view is open)" if proc else ""), w - 1)
        scr.refresh()
        if scr.getch() in (ord("q"), ord("Q")):
            return
        if proc and proc.poll() is not None:
            time.sleep(0.5)
            feed(st, tail.read())
            return
        time.sleep(interval)


def loop_plain(st, tail, proc, outpath, interval, clear):
    shown = -1
    while True:
        feed(st, tail.read())
        if not clear and st.n == shown:      # a log or a pipe: print again only when a program was added
            if proc and proc.poll() is not None:
                return
            time.sleep(interval)
            continue
        shown = st.n
        if clear:
            sys.stdout.write("\x1b[2J\x1b[H")
        print("\n".join(render(st, tail.path, child_tail(outpath) if proc else ())))
        sys.stdout.flush()
        if proc and proc.poll() is not None:
            time.sleep(0.3)
            feed(st, tail.read())
            return
        time.sleep(interval)


def main():
    argv = sys.argv[1:]
    child = []
    if "--" in argv:
        i = argv.index("--")
        argv, child = argv[:i], argv[i + 1:]
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("log", nargs="?", help="the soak JSONL log (with --run: taken from soak.py's --log)")
    ap.add_argument("--run", action="store_true", help="run board/soak/soak.py with the arguments after -- and show it")
    ap.add_argument("--once", action="store_true", help="read the whole log, print one snapshot, stop")
    ap.add_argument("--plain", action="store_true", help="no curses: print a fresh snapshot every interval")
    ap.add_argument("--interval", type=float, default=1.0)
    a = ap.parse_args(argv)
    path = a.log or (log_arg(child) if a.run else None)
    if not path:
        ap.error("give a log file, or --run -- <soak.py arguments>")
    st, tail, proc, outpath = State(), Tail(path), None, path + ".out"
    if a.run:
        if os.path.exists(path):
            tail.pos = os.path.getsize(path)      # soak.py appends; only this run's records are shown
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        outf = open(outpath, "w")
        proc = subprocess.Popen([sys.executable, os.path.join(HERE, "soak.py")] + child, stdout=outf, stderr=subprocess.STDOUT)
    elif not os.path.exists(path) and not a.once:
        print(f"waiting for {path} ...")
    try:
        if a.once:
            feed(st, tail.read())
            print("\n".join(render(st, path)))
        elif a.plain or not sys.stdout.isatty():
            loop_plain(st, tail, proc, outpath, a.interval, sys.stdout.isatty())
        else:
            import curses
            curses.wrapper(loop_curses, st, tail, proc, outpath, a.interval)
            print("\n".join(render(st, path)))
    except KeyboardInterrupt:
        pass
    finally:
        rc = 0
        if proc:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(10)
                except subprocess.TimeoutExpired:
                    proc.kill()
            rc = proc.returncode if proc.returncode in (0, 1) else 0
            feed(st, tail.read())
        print(st.summary())
    sys.exit(rc if proc else 0)


if __name__ == "__main__":
    main()
