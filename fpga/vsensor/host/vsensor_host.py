#!/usr/bin/env python3
"""vsensor_host.py — the laptop's side of the on-die sensor and load-step bench (doc/vsensor.md).

    vsensor_host.py --port /dev/serial/by-id/usb-Digilent_...-if01-port0 hello
    vsensor_host.py --port ... status
    vsensor_host.py --port ... capture --pre 64 --post 960 --trig soft --out cap.csv
    vsensor_host.py --port ... stream --windows 20 --win-log2 17 --out stream.csv
    vsensor_host.py --port ... phase --steps 20 --window-log2 16 --out phase.csv     # tap position vs fine phase
    vsensor_host.py --port ... ramp --period 1000 --duty 500 --max-groups 4          # raise the load step by step

Framing (fpga/vsensor/rtl/vs_ctrl.v has the same table): 0xC3 | type | len u16 LE | payload | CRC-16/CCITT-FALSE u16 LE
over type, len and payload; the same frames as doc/kem_demo.md. The register map is in vs_ctrl.v's header.

Safety (the FPGA Force house rules, brief D9-pre): the load starts at 0 groups and `ramp` raises it one group at a time,
reading STATUS between steps; it stops on any reset, loss of lock or a silent board. The hardware also clamps to
SAFE_GROUPS and runs only while switch SW0 is up. pyserial is used if installed, else termios.
"""
import argparse
import csv
import os
import struct
import sys
import time

SYNC = 0xC3
T_PING, T_WRITE, T_READ, T_READBUF = 0x00, 0x01, 0x02, 0x03
R_HELLO, R_REG, R_BUF, R_STREAM, R_NAK = 0x80, 0x81, 0x83, 0x84, 0xFF
NAK_WHY = {1: "bad CRC", 2: "unknown type", 3: "bad length"}
REG = dict(ID=0x00, STATUS=0x01, CTRL=0x02, CAP_DEC=0x03, PRE=0x04, POST=0x05, TRIG_SRC=0x06, STREAM=0x07,
           LOAD_HI=0x08, LOAD_LO=0x09, LOAD_PERIOD=0x0A, LOAD_DUTY=0x0B, LOAD_NPER=0x0C, SWEEP_MODE=0x0D,
           SWEEP_STEP=0x0E, SWEEP_COUNT=0x0F, PS_POS=0x10, XADC=0x11, RO_COUNT=0x12, RO_CFG=0x13, CAP_START=0x14,
           CAP_LEN=0x15, SAFE_GROUPS=0x16, GROUPS=0x17, BURSTS_DONE=0x18, HI_CUR=0x19, PERIOD_CUR=0x1A,
           DUTY_CUR=0x1B, XADC_UPDATES=0x1C, STREAM_LOST=0x1D)
CTRL = dict(ARM=1, SOFT=2, LOAD_START=4, LOAD_STOP=8, PS_INC=16, PS_DEC=32, CLEAR=64)
STATUS_BITS = ["locked", "armed", "done", "load_running", "sweeping", "xadc_valid", "interlock_open", "sat_seen",
               "ps_busy", "stream_lost"]
SENSORS = ["near", "other_region", "far"]


def crc16(data, crc=0xFFFF):
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def frame(ftype, payload=b""):
    body = bytes([ftype, len(payload) & 0xFF, len(payload) >> 8]) + payload
    return bytes([SYNC]) + body + crc16(body).to_bytes(2, "little")


def xadc_temp_c(code):
    """UG480: temperature (C) = code x 503.975 / 65536 - 273.15 (code is the 16-bit left-justified result)."""
    return code * 503.975 / 65536.0 - 273.15


def xadc_vccint_v(code):
    """UG480: VCCINT (V) = code x 3.0 / 65536."""
    return code * 3.0 / 65536.0


def decode_word(w):
    """One capture word: three counts, the STEP level, the trigger-event flag, out-of-range, the index nibble."""
    return dict(near=w & 0xFF, other=(w >> 8) & 0xFF, far=(w >> 16) & 0xFF, step=(w >> 24) & 1,
                trig=(w >> 25) & 1, sat=(w >> 26) & 1, idx=(w >> 28) & 0xF)


def decode_stream(p):
    """The 50-byte window summary (vs_stream.v)."""
    seq, wl, flags, vcc, temp, ro = struct.unpack_from("<IBBHHI", p, 0)
    n = 1 << wl
    out = dict(seq=seq, win_log2=wl, n=n, flags=flags, vccint_code=vcc, temp_code=temp, ro=ro,
               vccint_v=xadc_vccint_v(vcc), temp_c=xadc_temp_c(temp), wave=(flags >> 3) & 1)
    off = 14
    for i, name in enumerate(SENSORS):
        s, sq_lo, sq_hi, mn, mx = struct.unpack_from("<IIHBB", p, off)
        sq = sq_lo | (sq_hi << 32)
        mean = s / n
        var = sq / n - mean * mean
        out[name] = dict(sum=s, sumsq=sq, mean=mean, var=var, std=max(var, 0.0) ** 0.5, min=mn, max=mx,
                         out_of_range=bool(flags >> i & 1))
        off += 12
    return out


class Timeout(Exception):
    pass


class Link:
    def __init__(self, port, baud):
        self.fd = None
        self.ser = None
        try:
            import serial
            self.ser = serial.Serial(port, baud, timeout=0.05)
        except ImportError:
            import termios
            self.fd = os.open(port, os.O_RDWR | os.O_NOCTTY)
            attrs = termios.tcgetattr(self.fd)
            speed = getattr(termios, "B%d" % baud)
            attrs[0] = 0; attrs[1] = 0; attrs[2] = termios.CS8 | termios.CLOCAL | termios.CREAD; attrs[3] = 0
            attrs[4] = attrs[5] = speed
            attrs[6][termios.VMIN] = 0; attrs[6][termios.VTIME] = 1
            termios.tcsetattr(self.fd, termios.TCSANOW, attrs)

    def write(self, b):
        if self.ser:
            self.ser.write(b)
        else:
            os.write(self.fd, b)

    def read1(self):
        if self.ser:
            d = self.ser.read(1)
        else:
            d = os.read(self.fd, 1)
        return d[0] if d else None

    def flush_in(self):
        t = time.time()
        while time.time() - t < 0.1:
            if self.read1() is not None:
                t = time.time()

    def recv(self, timeout=5.0):
        t0 = time.time()
        st, body = 0, bytearray()
        while time.time() - t0 < timeout:
            b = self.read1()
            if b is None:
                continue
            if st == 0:
                if b == SYNC:
                    st, body = 1, bytearray()
            else:
                body.append(b)
                if len(body) >= 3 and len(body) == 3 + (body[1] | body[2] << 8) + 2:
                    data, crc = bytes(body[:-2]), int.from_bytes(body[-2:], "little")
                    if crc16(data) != crc:
                        st = 0
                        continue
                    return data[0], data[3:]
        raise Timeout("no frame within %.1f s" % timeout)

    def call(self, ftype, payload=b"", timeout=5.0, skip_stream=True):
        self.write(frame(ftype, payload))
        while True:
            t, p = self.recv(timeout)
            if t == R_STREAM and skip_stream:
                continue
            if t == R_NAK:
                raise RuntimeError("NAK: %s" % NAK_WHY.get(p[0], p[0]))
            return t, p

    def wr(self, name, val):
        a = REG[name] if isinstance(name, str) else name
        t, p = self.call(T_WRITE, bytes([a]) + struct.pack("<I", val & 0xFFFFFFFF))
        return struct.unpack_from("<I", p, 1)[0]

    def rd(self, name):
        a = REG[name] if isinstance(name, str) else name
        t, p = self.call(T_READ, bytes([a]))
        return struct.unpack_from("<I", p, 1)[0]

    def ctrl(self, *names):
        self.wr("CTRL", sum(CTRL[n] for n in names))

    def status(self):
        v = self.rd("STATUS")
        return {n: bool(v >> i & 1) for i, n in enumerate(STATUS_BITS)}

    def hello(self):
        t, p = self.call(T_PING)
        ident, taps, groups, safe = struct.unpack("<IHBB", p)
        return dict(id=hex(ident), taps=taps, groups=groups, safe_groups=safe)

    def readbuf(self, start, count):
        t, p = self.call(T_READBUF, struct.pack("<HH", start, count), timeout=30.0)
        s, c = struct.unpack_from("<HH", p, 0)
        return [struct.unpack_from("<I", p, 4 + 4 * i)[0] for i in range(c)]

    def capture(self, pre, post, trig="soft", cap_dec=0, wait=10.0, load_start=False):
        """Arm, wait for the trigger, read all words. trig: soft | rise | fall | edge. Returns the decoded words
        (index `pre` is the trigger sample) with the XADC codes read at the end."""
        src = dict(soft=0, rise=1, fall=2, edge=3)[trig]
        self.ctrl("CLEAR")
        self.wr("CAP_DEC", cap_dec); self.wr("PRE", pre); self.wr("POST", post); self.wr("TRIG_SRC", src)
        self.ctrl("ARM")
        time.sleep(0.05 + (pre << cap_dec) * 1e-8)           # let the pre-trigger window fill
        if load_start:
            self.ctrl("LOAD_START")
        if trig == "soft":
            self.ctrl("SOFT")
        t0 = time.time()
        while not self.status()["done"]:
            if time.time() - t0 > wait:
                raise Timeout("capture did not complete (no trigger?)")
        n = self.rd("CAP_LEN")
        words = self.readbuf(0, n)
        x = self.rd("XADC")
        return [decode_word(w) for w in words], dict(vccint_code=x & 0xFFFF, temp_code=x >> 16, ro=self.rd("RO_COUNT"))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", default=os.environ.get("VSENSOR_PORT", ""), help="serial device (or $VSENSOR_PORT)")
    ap.add_argument("--baud", type=int, default=921600, help="921600 for the default build (CLKS_PER_BIT 109); 115200 if built with 868")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("hello")
    sub.add_parser("status")
    c = sub.add_parser("capture")
    c.add_argument("--pre", type=int, default=64); c.add_argument("--post", type=int, default=960)
    c.add_argument("--trig", default="soft", choices=["soft", "rise", "fall", "edge"])
    c.add_argument("--dec", type=int, default=0); c.add_argument("--out", default="capture.csv")
    c.add_argument("--load-hi", type=int, default=None); c.add_argument("--load-lo", type=int, default=0)
    c.add_argument("--period", type=int, default=1000); c.add_argument("--duty", type=int, default=500)
    s = sub.add_parser("stream")
    s.add_argument("--windows", type=int, default=10); s.add_argument("--win-log2", type=int, default=17)
    s.add_argument("--out", default="stream.csv")
    ph = sub.add_parser("phase")
    ph.add_argument("--steps", type=int, default=20); ph.add_argument("--window-log2", type=int, default=16)
    ph.add_argument("--stride", type=int, default=2); ph.add_argument("--out", default="phase.csv")
    r = sub.add_parser("ramp")
    r.add_argument("--period", type=int, default=1000); r.add_argument("--duty", type=int, default=500)
    r.add_argument("--max-groups", type=int, default=1); r.add_argument("--dwell", type=float, default=2.0)
    a = ap.parse_args()
    if not a.port:
        sys.exit("need --port (or VSENSOR_PORT)")
    L = Link(a.port, a.baud)
    L.flush_in()

    if a.cmd == "hello":
        print(L.hello())
    elif a.cmd == "status":
        print(L.hello()); print(L.status())
        x = L.rd("XADC")
        print("VCCINT %.4f V  die %.1f C  RO %d" % (xadc_vccint_v(x & 0xFFFF), xadc_temp_c(x >> 16), L.rd("RO_COUNT")))
    elif a.cmd == "capture":
        h = L.hello()
        if a.load_hi is not None:
            if a.load_hi > h["safe_groups"]:
                sys.exit("load-hi %d exceeds the build's safe groups %d" % (a.load_hi, h["safe_groups"]))
            L.wr("LOAD_HI", a.load_hi); L.wr("LOAD_LO", a.load_lo); L.wr("LOAD_PERIOD", a.period); L.wr("LOAD_DUTY", a.duty)
            L.wr("LOAD_NPER", 3)
        words, x = L.capture(a.pre, a.post, a.trig, a.dec, load_start=a.load_hi is not None)
        with open(a.out, "w", newline="") as f:
            w = csv.writer(f); w.writerow(["i", "near", "other", "far", "step", "trig", "sat", "idx"])
            for i, d in enumerate(words):
                w.writerow([i, d["near"], d["other"], d["far"], d["step"], d["trig"], d["sat"], d["idx"]])
        print("%d words to %s; VCCINT %.4f V, die %.1f C" % (len(words), a.out, xadc_vccint_v(x["vccint_code"]), xadc_temp_c(x["temp_code"])))
    elif a.cmd == "stream":
        L.wr("STREAM", (a.win_log2 << 8) | 1)
        rows = []
        while len(rows) < a.windows:
            t, p = L.recv(30.0)
            if t == R_STREAM:
                rows.append(decode_stream(p))
        L.wr("STREAM", 0)
        with open(a.out, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["seq", "n", "vccint_v", "temp_c", "ro"] + [f"{s}_{k}" for s in SENSORS for k in ("mean", "std", "min", "max")])
            for d in rows:
                w.writerow([d["seq"], d["n"], "%.5f" % d["vccint_v"], "%.2f" % d["temp_c"], d["ro"]] +
                           [("%.4f" % d[s][k]) if k in ("mean", "std") else d[s][k] for s in SENSORS for k in ("mean", "std", "min", "max")])
        print("%d windows to %s" % (len(rows), a.out))
    elif a.cmd == "phase":
        # tap position vs fine phase: how many taps one 17.86 ps step is (the delay per tap), at the present supply
        L.wr("STREAM", (a.window_log2 << 8) | 1)
        rows = []
        for k in range(-a.steps, a.steps + 1):
            target = k * a.stride
            while True:
                pos = struct.unpack("<i", struct.pack("<I", L.rd("PS_POS") & 0xFFFFFFFF))[0]
                if pos == target:
                    break
                L.ctrl("PS_INC" if pos < target else "PS_DEC")
                while L.status()["ps_busy"]:
                    pass
            while True:
                t, p = L.recv(30.0)
                if t == R_STREAM:
                    break
            d = decode_stream(p)
            rows.append((target, d["near"]["mean"], d["other_region"]["mean"], d["far"]["mean"]))
        L.wr("STREAM", 0)
        with open(a.out, "w", newline="") as f:
            w = csv.writer(f); w.writerow(["ps_steps", "near", "other", "far"]); w.writerows(rows)
        print("phase sweep to %s (one step = 17.86 ps)" % a.out)
    elif a.cmd == "ramp":
        h = L.hello()
        if a.max_groups > h["safe_groups"]:
            sys.exit("max-groups %d exceeds the build's safe groups %d" % (a.max_groups, h["safe_groups"]))
        if not L.status()["interlock_open"]:
            sys.exit("interlock closed: raise SW0 on the board")
        L.wr("LOAD_PERIOD", a.period); L.wr("LOAD_DUTY", a.duty); L.wr("LOAD_NPER", 0); L.wr("LOAD_LO", 0)
        try:
            for g in range(1, a.max_groups + 1):
                L.ctrl("LOAD_STOP"); L.wr("LOAD_HI", g); L.ctrl("LOAD_START")
                time.sleep(a.dwell)
                s = L.status()
                x = L.rd("XADC")
                print("groups %d: VCCINT %.4f V  die %.1f C  locked=%s" % (g, xadc_vccint_v(x & 0xFFFF), xadc_temp_c(x >> 16), s["locked"]))
                if not s["locked"]:
                    raise RuntimeError("lost lock: stopping")
        finally:
            try:
                L.ctrl("LOAD_STOP")
            except Exception:
                pass


if __name__ == "__main__":
    main()
