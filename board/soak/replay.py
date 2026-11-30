#!/usr/bin/env python3
"""replay.py — replay one soak program in simulation (board/soak/replay.sh <log line | record.jsonl | failure dir>).

From the record (seed, generator configuration, interrupt seed) it rebuilds the program and then
  1. runs it in Spike for the expected signature,
  2. runs it on the bare core (tests/isa/tb_isa.v, no ROM, no interrupts) in lockstep with Spike, instruction by
     instruction (tests/isa/lockstep.py): a core bug shows up at the first instruction that differs,
  3. runs it on the board top level in Icarus through the loader ROM, over the UART, with the same interrupt seed,
     and compares the returned signature with Spike's.
Each step prints one line; the exit status is non-zero if any step fails.
"""
import argparse
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import soak  # noqa: E402


def load_record(arg):
    if os.path.isdir(arg):
        arg = os.path.join(arg, "record.jsonl")
    text = open(arg).read() if os.path.exists(arg) else arg
    line = [l for l in text.splitlines() if l.strip()][0]
    return json.loads(line)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("record", help="a JSON log line, a file holding one, or a failure directory (soak_fail/seedN)")
    ap.add_argument("--work", default=os.path.join(ROOT, "build", "soak", "replay"))
    ap.add_argument("--skip-lockstep", action="store_true")
    ap.add_argument("--skip-board", action="store_true", help="skip the board top-level run (the slow one)")
    a = ap.parse_args()
    rec = load_record(a.record)
    seed = rec["seed"]
    out = os.path.join(a.work, f"seed{seed}")
    os.makedirs(out, exist_ok=True)
    print(f"replay seed {seed}: config {rec['config']}, {rec['blocks']} blocks x {rec['reps']} reps, "
          f"irq_seed {rec['irq_seed']} min {rec['irq_min']} mask {rec['irq_mask']}")
    if rec["config"] == "kem_kat":
        b = soak.build_kem(out, rec["reps"])
    else:
        b = soak.build(seed, out, {"config": rec["config"], "blocks": rec["blocks"], "reps": rec["reps"]})
    ok = True
    want = rec.get("expected_hash")
    print(f"  Spike: expected signature hash {b['expected_hash']:08x}" + (f" (log line: {want})" if want else ""), end="")
    if want and want != f"{b['expected_hash']:08x}":
        print("  DIFFERS from the log: the generator or Spike changed")
        ok = False
    else:
        print("  ok")

    if not a.skip_lockstep and rec["config"] != "kem_kat":
        isa = os.path.join(ROOT, "tests", "isa")
        vvp = os.path.join(a.work, "tb_isa_32k.vvp")
        if not os.path.exists(vvp):
            subprocess.run(["iverilog", "-g2005", "-DTB_MEM_DEPTH=32768", "-o", vvp, "-I", os.path.join(ROOT, "rtl", "pkg"),
                            "-I", os.path.join(ROOT, "rtl", "core"), *sorted(os.popen(f"ls {ROOT}/rtl/core/*.v {ROOT}/rtl/cache/*.v").read().split()),
                            f"{ROOT}/rtl/bus/axi_interconnect.v", f"{ROOT}/rtl/bus/axi_sram.v", f"{ROOT}/rtl/bus/axi_periph_bridge.v",
                            *sorted(os.popen(f"ls {ROOT}/rtl/periph/*.v").read().split()), f"{ROOT}/rtl/brv32p_soc.v", f"{isa}/tb_isa.v"], check=True)
        bare = os.path.join(out, "bare.elf")
        subprocess.run([soak.CROSS + "objcopy", "-O", "binary", bare, os.path.join(out, "bare.bin")], check=True)
        subprocess.run([sys.executable, os.path.join(isa, "elf2hex.py"), os.path.join(out, "bare.bin"), os.path.join(out, "bare.hex")], check=True)
        tohost = hex(soak.symbol(bare, "tohost"))[2:]
        trace = os.path.join(out, "bare.trace")
        r = subprocess.run(["vvp", "-n", vvp, f"+hex={out}/bare.hex", f"+tohost={tohost}", f"+trace={trace}", "+timeout=400000000"],
                           capture_output=True, text=True, cwd=out)
        res = [l for l in r.stdout.splitlines() if l.startswith("RESULT")]
        spk = os.path.join(out, "bare.spike")
        with open(spk, "w") as f:
            subprocess.run([soak.SPIKE, f"--isa={soak.MARCH}", "--priv=m", "-m0x80000000:0x20000", "--log-commits", bare],
                           stderr=f, stdout=subprocess.DEVNULL, timeout=600)
        ls = subprocess.run([sys.executable, os.path.join(isa, "lockstep.py"), trace, spk], capture_output=True, text=True)
        last = ls.stdout.strip().splitlines()[-1] if ls.stdout.strip() else "no output"
        good = bool(res) and res[0].startswith("RESULT PASS") and last.startswith("MATCH")
        ok &= good
        print(f"  bare core vs Spike lockstep: {res[0] if res else 'no RESULT'}; {last}  {'ok' if good else 'FAIL'}")

    if not a.skip_board:
        port = soak.Sim(os.path.join(out, "sim"), 4_000_000_000)
        try:
            board = soak.Board(port, 900, True)
            if not board.wait_hello(900):
                print("  board top level: no HELLO")
                sys.exit(1)
            board.load(soak.PROG_BASE, b["image"])
            res = board.run(b["entry"], b["exc"], b["sig_addr"], b.get("sig_words", 96), rec["irq_seed"], rec["irq_min"],
                            rec["irq_mask"], rec.get("budget", 100_000_000), timeout=3600)
        finally:
            port.close()
        good = res["status"] == 0 and res["sig"] == b["expected"] and res["rom_ok"]
        ok &= good
        print(f"  board top level through the loader: status {res['status']}, {res['cycles']} cycles, {res['instret']} instructions, "
              f"{res['interrupts']} interrupts; signature {'MATCHES Spike' if good else 'DIFFERS from Spike'}  {'ok' if good else 'FAIL'}")
        if not good and res["sig"] != b["expected"]:
            for d in soak.diff_words(b["expected"], res["sig"])[:8]:
                print(f"    {d['word']}: expected {d['expected']} got {d['actual']}")
    print("REPLAY " + ("PASS" if ok else "FAIL"))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
