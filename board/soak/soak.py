#!/usr/bin/env python3
"""soak.py — the host side of the board soak (doc/board_soak.md).

    soak.py --port /dev/serial/by-id/usb-Digilent_...-if01-port0 --count 0 --log soak.jsonl    # the board, until stopped
    soak.py --sim --count 12 --log sim.jsonl                                                  # the board top level in Icarus

Each seed: gen_soak.py writes a random program that ends by storing a signature (x1..x31, mscratch and a 64-word data
buffer); Spike runs it (--priv=m, the core's ISA string) for the expected signature; the program goes to the board over
the loader's framed UART protocol (the fpga/kem frames: 0xC3 | type | len | payload | CRC-16), runs there with a
pseudo-random timer interrupt that the ROM makes invisible (irq_seed in the log), and the signature that comes back is
compared with Spike's, word for word. One JSON line per program goes to --log. A mismatch or a HANG saves everything
needed to replay it in simulation (--fail-dir; replay.sh). The next programs are built and run in Spike while the
board runs the current one.
"""
import argparse
import errno
import hashlib
import json
import os
import random
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "fpga", "kem"))
sys.path.insert(0, os.path.join(ROOT, "board", "harness"))
import gen_soak  # noqa: E402
import sc_quantum  # noqa: E402
import host as kem  # noqa: E402  (the KEM demo's framing: crc16, frame, SYNC, Timeout)

CROSS = os.environ.get("CROSS", "riscv64-unknown-elf-")
# Spike: SPIKE overrides; else the patched build (tools/spike_patches: a single hart keeps its LR reservation across the
# 5000-instruction quantum, so an SC right after such an LR is deterministic), else the stock one
_SPIKE_PATCHED = os.path.expanduser("~/.local/opt/spike-soak/bin/spike")
SPIKE = os.environ.get("SPIKE") or (_SPIKE_PATCHED if os.path.exists(_SPIKE_PATCHED) else os.path.expanduser("~/.local/opt/spike/bin/spike"))
# the core's ISA string, as tests/random/run_random.sh (AMO=1 adds the A extension, which the "amo" configuration needs)
MARCH = "rv32imac_zicsr_zifencei" if gen_soak.HAS_AMO else "rv32imc_zicsr_zifencei"
PROG_BASE = 0x80004000
ROM_DONE = 0x80000004
T_PING, T_LOAD, T_RUN, T_PEEK, T_LED, T_BAUD = 0x00, 0x10, 0x11, 0x12, 0x13, 0x14
R_HELLO, R_ACK, R_RESULT, R_MEM, R_NAK = 0x80, 0x90, 0x91, 0x92, 0xFF
NAK_WHY = {1: "bad CRC", 2: "unknown type", 3: "bad length", 5: "address out of range"}
HPM_NAMES = ["load_use", "mul_use", "csr_use", "muldiv_busy", "mispredict_flush", "trap_mret_fencei", "icache_miss_cyc",
             "dcache_miss_cyc", "straddle", "other", "cond_branches", "mispredicts", "icache_stalls", "dcache_stalls"]
CLK_HZ = 50_000_000
CHUNK = 1024


def lib(*args):
    return os.path.join(ROOT, *args)


# ---- transports: write(bytes), read(n, timeout) -> bytes (raises kem.Timeout), set_baud(b), brk(), close() ---------

class Serial:
    """The board's USB-UART bridge (pyserial)."""

    def __init__(self, path, baud):
        import serial
        self.ser = serial.Serial(path, baud, timeout=0)

    def write(self, data):
        self.ser.write(data)
        while True:
            try:
                self.ser.flush()                  # tcdrain: a signal can interrupt it (termios.error EINTR): retry
                break
            except Exception as e:
                if getattr(e, "args", [None])[0] != errno.EINTR:
                    raise

    def read(self, n, timeout):
        out = b""
        end = time.time() + timeout
        while len(out) < n:
            left = end - time.time()
            if left <= 0:
                raise kem.Timeout()
            chunk = self.ser.read(n - len(out))
            if chunk:
                out += chunk
            else:
                time.sleep(0.0005)
        return out

    def set_baud(self, baud):
        self.ser.baudrate = baud

    def idle(self):
        """The quiet time on the RX line that arms the harness' decoder (it needs 2 ms of idle line before a frame)."""
        time.sleep(0.003)

    def brk(self):
        """A serial BREAK: the soak bitstream's SOAK_BREAK_RESET resets the SoC when the line stays low for 21 ms."""
        self.ser.send_break(0.3)

    def flush_input(self):
        self.ser.reset_input_buffer()

    def close(self):
        self.ser.close()


class Sim:
    """Icarus running build/soak/tb_soak.vvp (the board top level, the ROM, the real UART RTL)."""

    reply_timeout = 240.0          # the harness client's wait for a reply (wall seconds; Icarus is slow)

    def __init__(self, workdir, maxcycles, harness=False, sw=0x4000):
        os.makedirs(workdir, exist_ok=True)
        self.harness, self.nsent = harness, 0
        subprocess.run([os.path.join(HERE, "sim_soak.sh")], check=True, stdout=subprocess.DEVNULL,
                       env={**os.environ, "HARNESS": "1" if harness else "0"})
        self.rx, self.tx, self.brkf, self.ctlf, self.idlef = (os.path.join(workdir, n) for n in
                                                              ("host_to_board.bin", "board_to_host.hex", "brk", "ctl", "idle"))
        open(self.rx, "wb").close()
        open(self.tx, "w").close()
        open(self.idlef, "w").close()
        open(self.brkf, "w").write("0")
        open(self.ctlf, "w").write("%04x 00\n" % sw)
        self.out = open(self.rx, "ab", buffering=0)
        self.txf = open(self.tx, "r")
        self.buf = b""
        self.proc = subprocess.Popen(["vvp", "-n", lib("build", "soak", "tb_soak_h.vvp" if harness else "tb_soak.vvp"),
                                      f"+rx={self.rx}", f"+tx={self.tx}", f"+brk={self.brkf}", f"+maxcycles={maxcycles}"]
                                     + ([f"+ctl={self.ctlf}", f"+idle={self.idlef}"] if harness else []),
                                     stdout=open(os.environ["SOAK_VVP_LOG"], "w") if os.environ.get("SOAK_VVP_LOG") else subprocess.DEVNULL,
                                     stderr=subprocess.STDOUT)

    def write(self, data):
        self.out.write(data)
        self.nsent += len(data)

    def idle(self):
        """Harness builds: ask the testbench to leave the RX line quiet for its idle gap before the next byte (no gap for the board's 2 ms: the
        simulation's harness is built with a shorter one, doc/test_harness.md, permitted differences)."""
        if self.harness:
            with open(self.idlef, "a") as f:
                f.write(f"{self.nsent} 80\n")

    def set_physical(self, sw, btn=0):
        """The physical switches and buttons of the simulated board (the board has hands)."""
        with open(self.ctlf, "w") as f:
            f.write("%04x %02x\n" % (sw, btn))

    def read(self, n, timeout):
        end = time.time() + timeout
        while len(self.buf) < n:
            line = self.txf.readline()
            if line.endswith("\n"):
                self.buf += bytes([int(line, 16)])
                continue
            if line:
                self.txf.seek(self.txf.tell() - len(line))
            if time.time() > end or self.proc.poll() is not None:
                raise kem.Timeout()
            time.sleep(0.005)
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def set_baud(self, baud):
        pass                                   # the testbench follows the UART's divisor

    def brk(self):
        open(self.brkf, "w").write("1")
        time.sleep(40)                         # 2^20 core clocks in Icarus
        open(self.brkf, "w").write("0")

    def flush_input(self):
        pass

    def close(self):
        self.out.close()
        self.txf.close()
        if self.proc.poll() is None:
            self.proc.terminate()              # our own child, by its PID
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                self.proc.kill()


# ---- the board's loader protocol --------------------------------------------------------------------------------

class BoardError(Exception):
    pass


class Board:
    def __init__(self, port, timeout, sim):
        self.port, self.timeout, self.sim = port, timeout, sim
        self.baud = 115200
        self.harness = None        # a harness.Harness: with soft_reset set, reset() uses it instead of the BREAK
        self.soft_reset = False

    def read_frame(self, timeout):
        end = time.time() + timeout
        while self.port.read(1, max(0.0, end - time.time()))[0] != kem.SYNC:
            pass
        hdr = self.port.read(3, 5 + max(0.0, end - time.time()))
        n = hdr[1] | hdr[2] << 8
        payload = self.port.read(n, 5 + max(0.0, end - time.time())) if n else b""
        crc = int.from_bytes(self.port.read(2, 5 + max(0.0, end - time.time())), "little")
        if crc != kem.crc16(hdr + payload):
            raise ValueError("bad CRC from the board")
        return hdr[0], payload

    def call(self, ftype, payload=b"", want=None, timeout=None):
        self.port.write(kem.frame(ftype, payload))
        rtype, reply = self.read_frame(timeout or self.timeout)
        if rtype == R_NAK:
            raise BoardError("NAK: " + NAK_WHY.get(reply[0], str(reply[0])))
        if want is not None and rtype != want:
            raise BoardError(f"unexpected reply type 0x{rtype:02x}")
        return reply

    def hello(self):
        r = self.call(T_PING, want=R_HELLO)
        return {"id": chr(r[0]), "version": r[1], "rom_ok": bool(r[2]), "sw14": bool(r[3]), "sram_kb": r[4] | r[5] << 8}

    def wait_hello(self, timeout):
        """After a reset the ROM sends a HELLO on its own; drain it and then PING."""
        end = time.time() + timeout
        while time.time() < end:
            try:
                self.port.write(kem.frame(T_PING))
                rtype, _ = self.read_frame(min(2.0, max(0.1, end - time.time())))
                if rtype == R_HELLO:
                    return True
            except (kem.Timeout, ValueError):
                self.port.flush_input()
        return False

    def set_baud(self, baud):
        if self.sim or baud == self.baud:
            return
        div = round(CLK_HZ / baud) - 1
        self.call(T_BAUD, div.to_bytes(2, "little"), want=R_ACK)
        time.sleep(0.05)
        self.port.set_baud(baud)
        self.baud = baud
        time.sleep(0.05)
        self.port.flush_input()
        self.hello()

    def reset(self):
        """A serial BREAK resets the SoC (no JTAG): back to the bitstream's baud rate, wait for the ROM."""
        if self.harness is not None and self.soft_reset:
            self.harness.soft_reset()                    # the harness resets the SoC (REQ-TH-6), no 21 ms BREAK
        else:
            self.port.brk()
        self.baud = 115200
        self.port.set_baud(115200)
        time.sleep(0.2)
        self.port.flush_input()
        return self.wait_hello(20 if not self.sim else 600)

    def load(self, addr, data):
        for off in range(0, len(data), CHUNK):
            chunk = data[off:off + CHUNK]
            self.call(T_LOAD, (addr + off).to_bytes(4, "little") + chunk, want=R_ACK)

    def run(self, entry, exc, sig_addr, sig_words, irq_seed, irq_min, irq_mask, budget, timeout):
        pl = b"".join(x.to_bytes(4, "little") for x in (entry, exc, sig_addr, sig_words, irq_seed, irq_min, irq_mask, budget))
        self.port.write(kem.frame(T_RUN, pl))
        rtype, r = self.read_frame(timeout)
        if rtype == R_NAK:
            raise BoardError("NAK: " + NAK_WHY.get(r[0], str(r[0])))
        if rtype != R_RESULT:
            raise BoardError(f"unexpected reply type 0x{rtype:02x}")
        u = lambda o: int.from_bytes(r[o:o + 4], "little")
        n = u(28)
        return {"status": r[0], "rom_ok": bool(r[1]), "cycles": u(4), "instret": u(8), "interrupts": u(12), "sig_hash": u(16),
                "hang_pc": u(20), "lfsr": u(24), "hpm": {k: u(32 + 4 * i) for i, k in enumerate(HPM_NAMES)},
                "sig": [u(88 + 4 * i) for i in range(n)]}

    def led(self, value):
        try:
            self.call(T_LED, value.to_bytes(4, "little"), want=R_ACK)
        except (BoardError, kem.Timeout, ValueError):
            pass


# ---- building a program and its expected signature --------------------------------------------------------------

def sh(cmd, **kw):
    return subprocess.run(cmd, check=True, capture_output=True, **kw)


def symbol(elf, name):
    out = sh([CROSS + "nm", elf]).stdout.decode()
    for line in out.splitlines():
        f = line.split()
        if len(f) == 3 and f[2] == name:
            return int(f[0], 16)
    raise KeyError(name)


def build(seed, outdir, cfg, spike_sig=True):
    """Generate, assemble and run in Spike. Returns a dict with the image, the addresses and the expected signature."""
    os.makedirs(outdir, exist_ok=True)
    asm, info = gen_soak.make(seed, cfg.get("config"), cfg.get("blocks"), cfg.get("reps"), cfg.get("max_reps"), cfg.get("max_blocks"))
    S = os.path.join(outdir, "prog.S")
    open(S, "w").write(asm)
    common = ["-march=" + MARCH, "-mabi=ilp32", "-nostdlib", "-nostartfiles", "-static", "-mcmodel=medany",
              f"-Wl,--defsym=ROM_DONE=0x{ROM_DONE:08x}", "-Wl,--no-warn-rwx-segments"]
    elf = os.path.join(outdir, "prog.elf")
    sh([CROSS + "gcc", *common, "-T", os.path.join(HERE, "link_prog.ld"), S, "-o", elf])
    sh([CROSS + "objcopy", "-O", "binary", elf, os.path.join(outdir, "prog.bin")])
    spk = os.path.join(outdir, "spike.elf")
    sh([CROSS + "gcc", *common, "-DSPIKE_SIG", "-T", os.path.join(HERE, "link_spike.ld"), os.path.join(HERE, "stub_spike.S"), S, "-o", spk])
    bare = os.path.join(outdir, "bare.elf")               # the same without the signature print: tb_isa lockstep
    sh([CROSS + "gcc", *common, "-T", os.path.join(HERE, "link_spike.ld"), os.path.join(HERE, "stub_spike.S"), S, "-o", bare])
    t0 = time.time()
    r = subprocess.run(["timeout", "300", SPIKE, f"--isa={MARCH}", "--priv=m", "-m0x80000000:0x20000", spk], capture_output=True)
    sig = r.stdout
    if r.returncode != 0 or len(sig) != 4 * gen_soak.SIG_WORDS:
        raise RuntimeError(f"Spike run failed (rc {r.returncode}, {len(sig)} signature bytes): {r.stderr[-300:]!r}")
    words = [int.from_bytes(sig[i:i + 4], "little") for i in range(0, len(sig), 4)]
    img = open(os.path.join(outdir, "prog.bin"), "rb").read()
    return {"info": info, "image": img, "entry": symbol(elf, "_start"), "exc": symbol(elf, "rnd_trap"),
            "sig_addr": symbol(elf, "rnd_buf"), "sig_words": gen_soak.SIG_WORDS, "expected": words, "expected_hash": gen_soak.sig_hash(words),
            "spike_s": round(time.time() - t0, 2)}


def build_kem(outdir, reps):
    """The ML-KEM known-answer stress program (kem_kat.c): image, addresses, and the signature the model predicts."""
    os.makedirs(outdir, exist_ok=True)
    bench = lib("tests", "bench")
    with open(os.path.join(outdir, "bench_data.h"), "w") as f:
        f.write(sh([sys.executable, os.path.join(bench, "gen_data.py")]).stdout.decode())
    with open(os.path.join(outdir, "kem_data.h"), "w") as f:
        f.write(sh([sys.executable, os.path.join(bench, "gen_kem.py")]).stdout.decode())
    elf = os.path.join(outdir, "kem_kat.elf")
    sh([CROSS + "gcc", "-O2", "-falign-loops=4", "-mabi=ilp32", "-mcmodel=medany", "-ffreestanding", "-I", outdir, "-I", bench,
        "-march=rv32imc_zicsr", f"-DREPS={reps}", f"-Wl,--defsym=ROM_DONE=0x{ROM_DONE:08x}", "-Wl,--no-warn-rwx-segments",
        "-static", "-nostdlib", "-nostartfiles", "-T", os.path.join(HERE, "link_kem.ld"), os.path.join(HERE, "kem_start.S"),
        os.path.join(HERE, "kem_kat.c"), os.path.join(bench, "keccak.c"), os.path.join(bench, "mlkem_kem.c"),
        os.path.join(bench, "mlkem.c"), "-o", elf])
    sh([CROSS + "objcopy", "-O", "binary", elf, os.path.join(outdir, "kem_kat.bin")])
    sys.path.insert(0, os.path.join(bench))
    import gen_kem
    import mlkem
    d, z, m = gen_kem.rand_bytes(32, 61), gen_kem.rand_bytes(32, 67), gen_kem.rand_bytes(32, 71)
    ek, dk = mlkem.keygen(d, z, gen_kem.P)
    K, c = mlkem.encaps(ek, m, gen_kem.P)
    bad = bytearray(c)
    bad[100] ^= 0x5A
    Kb = mlkem.decaps(dk, bytes(bad), gen_kem.P)
    w = lambda b: [int.from_bytes(b[i:i + 4], "little") for i in range(0, 32, 4)]
    exp = [0] + w(K) + w(Kb) + [reps] + [0] * 14
    return {"info": {"config": "kem_kat", "blocks": 0, "reps": reps}, "image": open(os.path.join(outdir, "kem_kat.bin"), "rb").read(),
            "entry": symbol(elf, "_start"), "exc": symbol(elf, "kem_trap"), "sig_addr": symbol(elf, "sig"), "sig_words": 32,
            "expected": exp, "expected_hash": gen_soak.sig_hash(exp), "spike_s": 0}


def irq_params(seed, fraction, sim):
    """Interrupt settings from the seed alone, so a log line is enough to replay them."""
    r = random.Random(f"irq-{seed}")
    if r.random() >= fraction:
        return 0, 0, 0
    iseed = r.getrandbits(32) or 1
    k = r.choice([9, 10, 11, 12, 13]) if not sim else r.choice([11, 12])
    return iseed, 1200 + r.choice([0, 300, 800]), (1 << k) - 1


# ---- the soak loop -----------------------------------------------------------------------------------------------

class Stats:
    def __init__(self):
        self.programs = self.passed = self.failed = self.hangs = self.errors = self.refs = 0
        self.instret = self.cycles = self.interrupts = 0
        self.hpm = {k: 0 for k in HPM_NAMES}
        self.configs = {}
        self.t0 = time.time()

    def add(self, res, status, config):
        self.programs += 1
        c = self.configs.setdefault(config, [0, 0])
        c[0] += 1
        if status == "match":
            self.passed += 1
        elif status == "ref_sc_quantum":      # Spike artefact, not a core mismatch
            self.refs += 1
            c[1] += 1
        elif status == "hang":
            self.hangs += 1
            c[1] += 1
        elif status == "error":
            self.errors += 1
            c[1] += 1
        else:
            self.failed += 1
            c[1] += 1
        if res:
            self.instret += res["instret"]
            self.cycles += res["cycles"]
            self.interrupts += res["interrupts"]
            for k, v in res["hpm"].items():
                self.hpm[k] += v

    def line(self):
        el = max(1e-9, time.time() - self.t0)
        return (f"[soak {time.strftime('%H:%M:%S')}] programs {self.programs}  match {self.passed}  mismatch {self.failed}  "
                f"ref_sc_quantum {self.refs}  hang {self.hangs}  error {self.errors}  | instructions {self.instret:,}  cycles {self.cycles:,}  "
                f"interrupts {self.interrupts:,}  | {self.programs / el * 3600:.0f} programs/h")

    def coverage(self):
        ki = max(1, self.instret) / 1000
        # event 12 counts every mispredicted redirect (jumps too: doc/performance_counters.md), event 11 only conditional
        # branches, so the two are not a ratio: report both per 1000 instructions
        mp = self.hpm["mispredicts"] / ki
        cb = self.hpm["cond_branches"] / ki
        parts = [f"{k} {v:,} ({v / ki:.1f}/1000 instr)" for k, v in self.hpm.items() if k not in ("cond_branches", "mispredicts")]
        return ("  coverage: " + "; ".join(parts) + f"; retired conditional branches {self.hpm['cond_branches']:,} ({cb:.1f}/1000 instr), mispredicted redirects (branches and jumps) {self.hpm['mispredicts']:,} ({mp:.1f}/1000 instr)\n"
                "  configs (programs, failures): " + ", ".join(f"{k} {v[0]}/{v[1]}" for k, v in sorted(self.configs.items())))


def save_failure(fail_dir, rec, b, res, outdir):
    d = os.path.join(fail_dir, f"seed{rec['seed']}")
    os.makedirs(d, exist_ok=True)
    for f in ("prog.S", "prog.elf", "prog.bin", "spike.elf", "bare.elf"):
        src = os.path.join(outdir, f)
        if os.path.exists(src):
            open(os.path.join(d, f), "wb").write(open(src, "rb").read())
    json.dump({"record": rec, "expected_sig": [f"{w:08x}" for w in b["expected"]],
               "actual_sig": [f"{w:08x}" for w in res["sig"]] if res else None}, open(os.path.join(d, "failure.json"), "w"), indent=1)
    open(os.path.join(d, "record.jsonl"), "w").write(json.dumps(rec) + "\n")
    return d


def diff_words(exp, act):
    names = ([f"rnd_buf[{i}]" for i in range(64)] + [f"x{i}" for i in range(1, 32)] + ["mscratch"]) if len(exp) == gen_soak.SIG_WORDS \
        else [f"sig[{i}]" for i in range(len(exp))]
    return [{"word": names[i], "expected": f"{e:08x}", "actual": f"{a:08x}"} for i, (e, a) in enumerate(zip(exp, act)) if e != a]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--port", default=kem.DEFAULT_PORT)
    ap.add_argument("--baud", type=int, default=921600, help="the rate to switch to after the HELLO at 115200 (0: stay at 115200)")
    ap.add_argument("--sim", action="store_true", help="Icarus on the board top level instead of the board")
    ap.add_argument("--seed0", type=int, default=1)
    ap.add_argument("--count", type=int, default=100, help="programs to run (0: until stopped)")
    ap.add_argument("--configs", help="comma list of generator configurations (default: all, cycled by seed)")
    ap.add_argument("--irq-fraction", type=float, default=0.7, help="share of programs that run with random interrupts")
    ap.add_argument("--max-reps", type=int, help="cap the outer repeat count (--sim: 2)")
    ap.add_argument("--max-blocks", type=int, help="cap the blocks per program (--sim: 30)")
    ap.add_argument("--budget", type=int, default=100_000_000, help="cycles before the ROM's watchdog reports HANG")
    ap.add_argument("--log", default="soak.jsonl")
    ap.add_argument("--fail-dir", default="soak_fail")
    ap.add_argument("--work", default=None, help="scratch directory (default: build/soak/work)")
    ap.add_argument("--summary-every", type=int, default=25)
    ap.add_argument("--prefetch", type=int, default=6)
    ap.add_argument("--stop-after-failures", type=int, default=0, help="stop after this many failures (0: never)")
    ap.add_argument("--no-led", action="store_true")
    ap.add_argument("--board-irq", action="store_true", help="--sim: draw the interrupt settings as the board run does (the sim default uses slower interrupts)")
    ap.add_argument("--kem", type=int, default=0, metavar="REPS", help="instead of random programs: the ML-KEM-512 known-answer "
                    "stress program (REPS repetitions per run) under interrupts; --count runs, interrupt seeds from --seed0 up")
    ap.add_argument("--switches", help="harness builds: override switches before the run, e.g. 'SW14=1' or a hex word (doc/test_harness.md); "
                    "with --soft-reset the ROM sees them at its reset")
    ap.add_argument("--soft-reset", action="store_true", help="harness builds: reset the SoC through the harness (REQ-TH-6) instead of a serial BREAK, "
                    "at the start and after a hang")
    ap.add_argument("--harness-poll", action="store_true", help="harness builds: read the harness' counters between programs and report them (REQ-TH-10)")
    a = ap.parse_args()
    work = a.work or lib("build", "soak", "work_sim" if a.sim else "work")
    os.makedirs(work, exist_ok=True)
    names = a.configs.split(",") if a.configs else None
    if a.sim:
        a.max_reps = a.max_reps or 2
        a.max_blocks = a.max_blocks or 30
        a.baud = 0
    subprocess.run([lib("board", "soak", "build_rom.sh")], check=True, stdout=subprocess.DEVNULL)

    use_h = bool(a.switches or a.soft_reset or a.harness_poll)
    port = Sim(os.path.join(work, "sim"), 4_000_000_000, harness=use_h, sw=0x0000 if a.switches else 0x4000) if a.sim else Serial(a.port, 115200)
    import atexit
    atexit.register(port.close)               # the simulation's vvp must not outlive an early exit
    board = Board(port, 30 if not a.sim else 900, a.sim)
    hx = None
    if use_h:
        import harness
        hx = harness.Harness(port, board)
        if not hx.present():
            sys.exit("--switches/--soft-reset/--harness-poll need a bitstream built with HARNESS_EN=1 (the harness does not answer)")
        board.harness, board.soft_reset = hx, a.soft_reset
        if a.switches:
            hx.set_from_text(a.switches)
            print(f"harness: switches {a.switches} " + ("(SW15 is up: LOCAL control, the override is stored but not applied)" if hx.is_local() else "applied"))
        if a.soft_reset:
            hx.soft_reset()
            print("harness: SoC soft-reset")
    if not board.wait_hello(60 if not a.sim else 900):
        sys.exit("no HELLO from the board: is the soak bitstream loaded, SW14 up, and the board reset (CPU_RESET)?")
    h = board.hello()
    print(f"board: {h}")
    if not h["sw14"] or not h["rom_ok"]:
        print("warning: SW14 reads down or the ROM hash is bad")
    if a.baud and a.baud != 115200:
        try:
            board.set_baud(a.baud)
            print(f"UART at {a.baud} baud")
        except Exception as e:
            print(f"baud switch to {a.baud} failed ({e!r}); resetting and staying at 115200")
            if not board.reset():
                sys.exit("board does not answer after the reset")

    stats = Stats()
    logf = open(a.log, "a", buffering=1)
    stop = threading.Event()

    def prepare(seed):
        if a.kem:
            outdir = os.path.join(work, f"kem{seed}")
            return seed, outdir, build_kem(outdir, a.kem)
        cfg = {"config": gen_soak.config_for(seed, names), "max_reps": a.max_reps, "max_blocks": a.max_blocks}
        outdir = os.path.join(work, f"seed{seed}")
        return seed, outdir, build(seed, outdir, cfg)

    pool = ThreadPoolExecutor(max_workers=3)
    futures = {}
    nxt = a.seed0
    end = a.seed0 + a.count if a.count else None
    done = 0
    try:
        while not stop.is_set():
            while len(futures) < a.prefetch and (end is None or nxt < end):
                futures[nxt] = pool.submit(prepare, nxt)
                nxt += 1
            seed = min(futures) if futures else None
            if seed is None:
                break
            fut = futures.pop(seed)
            t0 = time.time()
            try:
                _, outdir, b = fut.result()
            except Exception as e:
                rec = {"seed": seed, "status": "error", "error": f"build: {e!r}"}
                logf.write(json.dumps(rec) + "\n")
                stats.add(None, "error", "?")
                print(f"seed {seed}: {rec['error']}")
                continue
            iseed, imin, imask = irq_params(seed, 1.0 if a.kem else a.irq_fraction, a.sim and not a.board_irq)
            if b["info"].get("config") == "amo":
                iseed, imin, imask = 0, 0, 0              # an interrupt clears the LR/SC reservation on the core, not in Spike
            rec = {"seed": seed, "time": time.strftime("%Y-%m-%dT%H:%M:%S"), **b["info"], "irq_seed": iseed, "irq_min": imin,
                   "irq_mask": imask, "image_bytes": len(b["image"]), "entry": b["entry"], "exc": b["exc"],
                   "sig_addr": b["sig_addr"], "expected_hash": f"{b['expected_hash']:08x}", "budget": a.budget, "sim": a.sim}
            res = None
            try:
                board.load(PROG_BASE, b["image"])
                res = board.run(b["entry"], b["exc"], b["sig_addr"], b["sig_words"], iseed, imin, imask, a.budget,
                                timeout=a.budget / CLK_HZ * 1.5 + 30 if not a.sim else 3600)
                status = "hang" if res["status"] == 1 else "match" if res["sig"] == b["expected"] and res["rom_ok"] and res["status"] == 0 else "mismatch"
                if res["status"] == 2:
                    status = "error"
                if res["sig_hash"] != gen_soak.sig_hash(res["sig"]):
                    rec["hash_note"] = "ROM hash differs from the host's hash of the returned words"
                    status = "mismatch" if status == "match" else status
            except (kem.Timeout, ValueError, BoardError) as e:
                status = "hang"
                rec["error"] = f"no result: {e!r}"
            if status == "mismatch" and rec["config"] == "amo" and not sc_quantum.is_patched(SPIKE):
                # cheap: only for a mismatching AMO program, and only with the stock Spike
                art, bnd, _ = sc_quantum.is_ref_artefact(SPIKE, os.path.join(outdir, "spike.elf"), MARCH)
                if art:
                    status = "ref_sc_quantum"
                    rec["ref_sc_quantum"] = bnd
            rec["status"] = status
            if res:
                rec.update({"actual_hash": f"{res['sig_hash']:08x}", "cycles": res["cycles"], "instret": res["instret"],
                            "interrupts": res["interrupts"], "lfsr_final": res["lfsr"], "rom_ok": res["rom_ok"], "hpm": res["hpm"],
                            "hang_pc": res["hang_pc"]})
                if status == "mismatch":
                    rec["diff"] = diff_words(b["expected"], res["sig"])
            if hx is not None and a.harness_poll:
                c = hx.counters()
                rec["harness"] = c
            rec["host_s"] = round(time.time() - t0, 3)
            logf.write(json.dumps(rec) + "\n")
            stats.add(res, status, rec["config"])
            done += 1
            if status != "match":
                d = save_failure(a.fail_dir, rec, b, res, outdir)
                print(f"seed {seed} ({rec['config']}): {status.upper()}  saved to {d}  (replay: board/soak/replay.sh {d}/record.jsonl)")
                if rec.get("diff"):
                    print("   first differences: " + ", ".join(f"{x['word']} exp {x['expected']} got {x['actual']}" for x in rec["diff"][:4]))
                if status in ("hang", "error"):
                    print("   resetting the SoC with a serial BREAK ...")
                    if not board.reset():
                        print("   the board does not answer after the reset: stopping")
                        break
                    if a.baud and a.baud != 115200:
                        try:
                            board.set_baud(a.baud)
                        except Exception:
                            board.reset()
            else:
                import shutil
                shutil.rmtree(outdir, ignore_errors=True)
            if not a.no_led and not a.sim and done % 10 == 0:
                board.led((stats.passed & 0xFFFF) << 16 | (0x0001 if not (stats.failed + stats.hangs + stats.errors) else 0x8001))
            if done % a.summary_every == 0:
                print(stats.line())
                print(stats.coverage())
            if a.stop_after_failures and stats.failed + stats.hangs + stats.errors >= a.stop_after_failures:
                break
    except KeyboardInterrupt:
        print("interrupted")
    finally:
        pool.shutdown(wait=False, cancel_futures=True)
        if hx is not None and a.harness_poll:
            try:
                print(f"harness counters: {hx.counters()}  (triggers on the loader's frames and bad-CRC drops are the measured false-trigger count)")
            except Exception as e:
                print(f"harness counters unavailable: {e!r}")
        print(stats.line())
        print(stats.coverage())
        port.close()
    sys.exit(0 if stats.failed + stats.hangs + stats.errors == 0 else 1)


if __name__ == "__main__":
    main()
