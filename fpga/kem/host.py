#!/usr/bin/env python3
"""host.py — the laptop's side of the ML-KEM-512 key exchange with the board (doc/kem_demo.md).

    host.py --port /dev/serial/by-id/usb-Digilent_...-if01-port0 --direction both     # the board
    host.py --sim --backend ref --direction board-keygen                               # Icarus, real UART RTL
    host.py --sim --backend both --direction host-keygen --table                       # ref and ext side by side

Directions: board-keygen (the board does KeyGen and sends ek, the host Encaps and sends ct, the board Decaps),
host-keygen (the host does KeyGen and sends ek, the board Encaps and answers ct, the host Decaps) or both.
Each side prints SHA3-256 of its shared secret; the secrets agree when the hashes are equal. The board never
sends the secret itself. The host's cryptography is the repo's own FIPS 203 model (tests/bench/mlkem.py, checked
against NIST's ACVP vectors), so no third-party package is needed; pyserial is used if installed, else termios.

Framing (kem_board.c has the same table): 0xC3 | type | len (u16 LE) | payload | CRC-16/CCITT-FALSE (u16 LE)
over type, len and payload. The sync byte lets either side find a frame start after noise; the length makes the
frames variable (800-byte ek, 768-byte ct); the CRC is there because a UART only detects a bad stop bit: a flipped
bit in ct would not be an error, it would be a valid ciphertext that ML-KEM's implicit rejection turns into a
different, random-looking secret, indistinguishable from an attack. With the CRC a corrupted frame is a NAK and a
retry, and a hash mismatch then means something else.
"""
import argparse
import hashlib
import json
import os
import random
import select
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tests", "bench"))
import mlkem  # noqa: E402  (the repo's FIPS 203 model)

P = mlkem.PARAMS[512]
SYNC = 0xC3
T_PING, T_KEYGEN, T_DECAPS, T_ENCAPS, T_TIMING = 0x00, 0x01, 0x02, 0x03, 0x04
R_HELLO, R_EK, R_HASH, R_CTHASH, R_CYCLES, R_NAK = 0x80, 0x81, 0x82, 0x83, 0x84, 0xFF
NAK_WHY = {1: "bad CRC", 2: "unknown type", 3: "bad length", 4: "no key yet"}
EK_BYTES, CT_BYTES = 800, 768
DEFAULT_PORT = "/dev/serial/by-id/usb-Digilent_Digilent_USB_Device_210292AE3B73-if01-port0"


def crc16(data, crc=0xFFFF):
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def frame(ftype, payload=b""):
    body = bytes([ftype, len(payload) & 0xFF, len(payload) >> 8]) + payload
    return bytes([SYNC]) + body + crc16(body).to_bytes(2, "little")


class Timeout(Exception):
    pass


# ---- transports: write(bytes), read(n, timeout) -> bytes (raises Timeout), close() ------------------------------

class SerialPort:
    """The board's USB-UART bridge: pyserial if it is installed, else termios (raw, 8N1, no flow control)."""

    def __init__(self, path, baud=115200):
        try:
            import serial
            self.ser = serial.Serial(path, baud, timeout=0)
            self.fd = None
        except ImportError:
            import termios
            self.ser = None
            self.fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
            a = termios.tcgetattr(self.fd)
            a[0] = 0                                    # iflag: no translation, no flow control
            a[1] = 0                                    # oflag
            a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
            a[3] = 0                                    # lflag: raw
            speed = {115200: termios.B115200, 9600: termios.B9600}[baud]
            a[4] = a[5] = speed
            termios.tcsetattr(self.fd, termios.TCSANOW, a)

    def write(self, data):
        if self.ser:
            self.ser.write(data)
            self.ser.flush()
        else:
            off = 0
            while off < len(data):
                select.select([], [self.fd], [])
                off += os.write(self.fd, data[off:])

    def read(self, n, timeout):
        out = b""
        end = time.time() + timeout
        while len(out) < n:
            left = end - time.time()
            if left <= 0:
                raise Timeout()
            if self.ser:
                chunk = self.ser.read(n - len(out))
                if not chunk:
                    time.sleep(0.002)
                out += chunk
            else:
                if select.select([self.fd], [], [], left)[0]:
                    out += os.read(self.fd, n - len(out))
        return out

    def close(self):
        if self.ser:
            self.ser.close()
        else:
            os.close(self.fd)


class SimPort:
    """Icarus running the board's top level with the real UART RTL (tb_kem_uart.v). The host's bytes are appended to
    a file the testbench polls; the board's bytes come back as hex lines in another file."""

    def __init__(self, backend, workdir, maxcycles):
        sim_sh = os.path.join(HERE, "sim.sh")
        subprocess.run([os.path.join(HERE, "build.sh"), backend], check=True, stdout=subprocess.DEVNULL)
        subprocess.run([sim_sh, backend], check=True)
        os.makedirs(workdir, exist_ok=True)
        self.rx = os.path.join(workdir, f"host_to_board_{backend}.bin")
        self.tx = os.path.join(workdir, f"board_to_host_{backend}.hex")
        open(self.rx, "wb").close()
        open(self.tx, "w").close()
        self.out = open(self.rx, "ab", buffering=0)
        self.txf = open(self.tx, "r")
        self.buf = b""
        self.proc = subprocess.Popen(["vvp", "-n", os.path.join(HERE, "build", f"simkem_{backend}.vvp"),
                                      f"+rx={self.rx}", f"+tx={self.tx}", f"+maxcycles={maxcycles}"],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)

    def write(self, data):
        self.out.write(data)

    def read(self, n, timeout):
        end = time.time() + timeout
        while len(self.buf) < n:
            line = self.txf.readline()
            if line.endswith("\n"):
                self.buf += bytes([int(line, 16)])
                continue
            if line:                                     # a partial line: wait for the rest
                self.txf.seek(self.txf.tell() - len(line))
            if time.time() > end or self.proc.poll() is not None:
                raise Timeout()
            time.sleep(0.01)
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def close(self):
        self.out.close()
        self.txf.close()
        if self.proc.poll() is None:
            self.proc.terminate()                        # our own child, by its PID
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                self.proc.kill()


# ---- the protocol --------------------------------------------------------------------------------------------

class Board:
    def __init__(self, port, timeout, verbose=False):
        self.port, self.timeout, self.verbose = port, timeout, verbose
        self.flip_next = False                           # --inject-error: corrupt one bit of the next request

    def read_frame(self, timeout):
        """One frame from the board: (type, payload); raises Timeout, or ValueError for a bad CRC."""
        end = time.time() + timeout
        while self.port.read(1, max(0.0, end - time.time()))[0] != SYNC:
            pass
        hdr = self.port.read(3, 5 + max(0.0, end - time.time()))
        n = hdr[1] | hdr[2] << 8
        payload = self.port.read(n, 5 + max(0.0, end - time.time())) if n else b""
        crc = int.from_bytes(self.port.read(2, 5 + max(0.0, end - time.time())), "little")
        if crc != crc16(hdr + payload):
            raise ValueError("bad CRC from the board")
        return hdr[0], payload

    def resync(self):
        """Get both ends back to 'waiting for a frame': zero bytes finish any half-received request (the board reads
        them as payload, sees a bad CRC and answers NAK) and are skipped otherwise; then drain what comes back."""
        self.port.write(bytes(2 + 32 + EK_BYTES + 8))
        time.sleep(0.3 if not isinstance(self.port, SimPort) else 0)
        while True:
            try:
                self.read_frame(self.timeout if isinstance(self.port, SimPort) else 1.0)
            except (Timeout, ValueError):
                return

    def call(self, ftype, payload=b"", want=None, tries=3):
        """Send a request, return the reply payload; NAK (bad CRC) and silence are retried."""
        for attempt in range(tries):
            data = frame(ftype, payload)
            if self.flip_next:
                self.flip_next = False
                data = data[:5] + bytes([data[5] ^ 0x01]) + data[6:] if len(data) > 6 else data[:-1] + bytes([data[-1] ^ 1])
                print("  (injected: one bit flipped in the request)")
            self.port.write(data)
            try:
                rtype, reply = self.read_frame(self.timeout)
            except (Timeout, ValueError) as e:
                print(f"  no usable reply ({e.__class__.__name__}); resynchronising and retrying")
                self.resync()
                continue
            if rtype == R_NAK:
                why = NAK_WHY.get(reply[0], reply[0])
                if reply[0] == 1 and attempt + 1 < tries:
                    print(f"  board answered NAK ({why}); retrying")
                    continue
                raise RuntimeError(f"board answered NAK: {why}")
            if want is not None and rtype != want:
                raise RuntimeError(f"unexpected reply type 0x{rtype:02x}")
            return reply
        raise RuntimeError("no reply from the board after retries")

    def hello(self):
        r = self.call(T_PING, want=R_HELLO)
        return {"backend": "ext" if r[0] else "ref", "version": r[1]}

    def timing(self):
        r = self.call(T_TIMING, want=R_CYCLES)
        v = [int.from_bytes(r[1 + 4 * i:5 + 4 * i], "little") for i in range(3)]
        return {"backend": "ext" if r[0] else "ref",
                **{k: (None if x == 0xFFFFFFFF else x) for k, x in zip(("keygen", "encaps", "decaps"), v)}}


def sha(b):
    return hashlib.sha3_256(b).digest()


def board_keygen(board, rng, tamper):
    """The board does KeyGen and Decaps; the host does Encaps."""
    d, z, m = rng(32), rng(32), rng(32)
    print("board KeyGen: send seed d||z ...")
    ek = board.call(T_KEYGEN, d + z, want=R_EK)
    ek_model, dk_model = mlkem.keygen(d, z, P)
    print(f"  ek received ({len(ek)} bytes), equals the model's KeyGen(d, z): {ek == ek_model}")
    if ek != ek_model:
        return False
    key, ct = mlkem.encaps(ek, m, P)
    print(f"host Encaps: ct {len(ct)} bytes, SHA3-256(K) {sha(key).hex()}")
    sent = ct
    if tamper:
        sent = bytearray(ct)
        sent[100] ^= 0x5A
        sent = bytes(sent)
        print("  (ciphertext tampered after Encaps, CRC computed over the tampered bytes)")
    got = board.call(T_DECAPS, sent, want=R_HASH)
    print(f"board Decaps: SHA3-256(K) {got.hex()}")
    expect = sha(mlkem.decaps(dk_model, sent, P))
    if tamper:
        ok = got != sha(key) and got == expect
        print("  implicit rejection: hashes differ, and the board's equals J(z || ct') from the model: "
              + ("PASS" if ok else "FAIL"))
    else:
        ok = got == sha(key)
        print("shared secrets " + ("MATCH" if ok else "DIFFER"))
    return ok


def host_keygen(board, rng, tamper):
    """The host does KeyGen and Decaps; the board does Encaps."""
    d, z, m = rng(32), rng(32), rng(32)
    ek, dk = mlkem.keygen(d, z, P)
    print(f"host KeyGen: ek {len(ek)} bytes; send m||ek to the board ...")
    reply = board.call(T_ENCAPS, m + ek, want=R_CTHASH)
    ct, h = reply[:CT_BYTES], reply[CT_BYTES:]
    print(f"board Encaps: ct {len(ct)} bytes, SHA3-256(K) {h.hex()}")
    key_model, ct_model = mlkem.encaps(ek, m, P)
    print(f"  ct equals the model's Encaps(ek, m): {ct == ct_model}")
    key = mlkem.decaps(dk, ct, P)
    print(f"host Decaps: SHA3-256(K) {sha(key).hex()}")
    ok = h == sha(key) and ct == ct_model
    print("shared secrets " + ("MATCH" if ok else "DIFFER"))
    return ok


def selftest(board):
    """The protocol's error paths: unknown type, bad length, no key yet, bad CRC (no KEM operation is run)."""
    ok = True

    def expect_nak(what, data, why):
        nonlocal ok
        board.port.write(data)
        rtype, reply = board.read_frame(board.timeout)
        good = rtype == R_NAK and reply[0] == why
        ok &= good
        print(f"  {what}: NAK({NAK_WHY.get(reply[0], reply[0])}) " + ("ok" if good else "WRONG"))

    expect_nak("unknown type 0x55", frame(0x55), 2)
    expect_nak("KEYGEN with 3 bytes", frame(T_KEYGEN, b"abc"), 3)
    expect_nak("DECAPS before any KeyGen", frame(T_DECAPS, bytes(CT_BYTES)), 4)
    bad = bytearray(frame(T_PING))
    bad[-1] ^= 0xFF
    expect_nak("bad CRC", bytes(bad), 1)
    print("  and PING still works afterwards:", board.hello())
    return ok


def table(rows):
    print(f"{'ML-KEM-512, cycles':<22}{'reference C':>14}{'Xbrvdsp ext':>14}{'speed-up':>10}")
    for op in ("keygen", "encaps", "decaps"):
        r, e = rows.get("ref", {}).get(op), rows.get("ext", {}).get(op)
        sp = f"{r / e:.2f}x" if r and e else "-"
        print(f"{op:<22}{r if r else '-':>14}{e if e else '-':>14}{sp:>10}")


def run_one(args, backend, port):
    board = Board(port, args.timeout)
    if isinstance(port, SimPort):
        # the board's boot HELLO is still going out when a request could arrive: wait for it, as a person would
        board.read_frame(args.timeout)
    h = board.hello()
    print(f"board: {h['backend']} build, protocol v{h['version']}")
    rng = random.Random(args.seed).randbytes if args.seed is not None else os.urandom
    board.flip_next = args.inject_error
    ok = True
    if args.selftest:
        ok &= selftest(board)
    if args.direction in ("board-keygen", "both"):
        ok &= board_keygen(board, rng, args.tamper)
    if args.direction in ("host-keygen", "both"):
        ok &= host_keygen(board, rng, args.tamper)
    t = board.timing()
    print(f"board timing ({t['backend']}, core cycles): KeyGen {t['keygen']}, Encaps {t['encaps']}, Decaps {t['decaps']}")
    return ok, t


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--port", default=DEFAULT_PORT, help="serial device (the board)")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--sim", action="store_true", help="run against Icarus (the board's top level, real UART RTL)")
    ap.add_argument("--backend", choices=("ref", "ext", "both"), default="ref", help="--sim: which build to run")
    ap.add_argument("--direction", choices=("board-keygen", "host-keygen", "both", "none"), default="both")
    ap.add_argument("--seed", type=int, default=None, help="deterministic seeds (default: os.urandom)")
    ap.add_argument("--tamper", action="store_true", help="flip a ciphertext byte: the secrets must then differ")
    ap.add_argument("--inject-error", action="store_true", help="flip one bit in the first request: expect NAK, retry")
    ap.add_argument("--selftest", action="store_true", help="also exercise the protocol's error paths")
    ap.add_argument("--timeout", type=float, default=None, help="seconds to wait for a reply (default 5; sim 900)")
    ap.add_argument("--maxcycles", type=int, default=60_000_000, help="--sim: stop the simulation after this many core cycles")
    ap.add_argument("--save", help="write the timing as JSON")
    ap.add_argument("--table", action="store_true", help="print ref and ext timing side by side (from --save files: --load)")
    ap.add_argument("--load", nargs="*", default=[], help="JSON timing files to merge into the table")
    args = ap.parse_args()
    if args.timeout is None:
        args.timeout = 900 if args.sim else 5
    rows = {}
    for f in args.load:
        t = json.load(open(f))
        rows[t["backend"]] = t
    ok = True
    if args.sim:
        for be in (("ref", "ext") if args.backend == "both" else (args.backend,)):
            print(f"== simulation, {be} build ==")
            port = SimPort(be, os.path.join(HERE, "build", "run"), args.maxcycles)
            try:
                good, t = run_one(args, be, port)
            finally:
                port.close()
            ok &= good
            rows[t["backend"]] = t
            if args.save:
                json.dump(t, open(args.save if args.backend != "both" else f"{args.save}.{be}.json", "w"))
    elif not args.load or args.direction != "both" or args.selftest:
        if not args.load:
            port = SerialPort(args.port, args.baud)
            try:
                good, t = run_one(args, None, port)
            finally:
                port.close()
            ok &= good
            rows[t["backend"]] = t
            if args.save:
                json.dump(t, open(args.save, "w"))
    if args.table or args.load:
        table(rows)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
