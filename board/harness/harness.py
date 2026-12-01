#!/usr/bin/env python3
"""harness.py — the host client of the in-FPGA test harness (doc/test_harness.md, REQ-TH-15).

    python3 board/harness/harness.py [--sim | --port P] read ID          one register
    python3 board/harness/harness.py [--port P] write MODE 0x1234        one register
    python3 board/harness/harness.py [--port P] snapshot                  an atomic snapshot of the SoC
    python3 board/harness/harness.py [--port P] sw SW1=1,SW2=0,SW5:3=3   override switches (SW15 stays physical)
    python3 board/harness/harness.py [--port P] sw clear                  back to the physical switches
    python3 board/harness/harness.py [--port P] soft-reset | hold | release | status

One API for two targets. A transport has the interface soak.py already uses: write(bytes), read(n, timeout), set_baud(b),
brk(), close(); the board is soak.Serial (the USB-UART), the simulation is soak.Sim (the board top level in Icarus, its UART
pins driven through files). Both add idle(): the quiet time on the RX line that arms the harness' decoder (2 ms on the board;
the simulation's own, shorter gap). A test written against Harness runs unchanged on either (tests/harness/test_shared.py).

Frame, both directions (9 bytes): 0x3C | op | addr | data[4] LE | CRC-16/CCITT-FALSE (LE) over op..data.
Ops 0x01 READ, 0x02 WRITE; replies 0x81, 0x82, 0xFF (NAK, data[0] = reason: 1 unknown op, 2 bad address, 3 read-only,
4 reserved). In a reply, addr bit 7 is the LOCAL flag (SW15 up: the override is off).
"""
import argparse
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "fpga", "kem"))
sys.path.insert(0, os.path.join(ROOT, "board", "soak"))
import host as kem  # noqa: E402  (crc16, Timeout)

SYNC = 0x3C
OP_READ, OP_WRITE = 0x01, 0x02
R_READ, R_WRITE, R_NAK = 0x81, 0x82, 0xFF
NAK_WHY = {1: "unknown op", 2: "bad address", 3: "read-only register", 4: "harness disabled (reserved)"}
ID_VALUE = 0x54480001

# word address (byte offset / 4) of each register
REGS = {"ID": 0x00, "CTRL": 0x01, "STATUS": 0x02, "MODE": 0x03, "SW_OVR": 0x04, "BTN_OVR": 0x05, "SW_EFF": 0x06,
        "SNAP_CTRL": 0x07, "SNAP_GPIO_OUT": 0x08, "SNAP_GPIO_IN": 0x09, "SNAP_CYCLE": 0x0A, "SNAP_STATUS": 0x0B,
        "ERR_CNT": 0x0C, "FRAMES_OK": 0x0D, "TRIG_CNT": 0x0E, "RULER": 0x0F,
        "MBOX0": 0x10, "MBOX1": 0x11, "MBOX2": 0x12, "MBOX3": 0x13}
for _i in range(15):
    REGS[f"SNAP_PERF{_i}"] = 0x20 + _i
RO = {"ID", "STATUS", "SW_EFF", "SNAP_GPIO_OUT", "SNAP_GPIO_IN", "SNAP_CYCLE", "SNAP_STATUS", "ERR_CNT", "FRAMES_OK", "TRIG_CNT",
      "RULER"} | {f"SNAP_PERF{i}" for i in range(15)}
FULL_SW_MASK, FULL_BTN_MASK = 0x7FFF, 0x1F             # every overridable input: SW0..SW14 (never SW15) and the five buttons
BUTTONS = {"C": 0, "U": 1, "L": 2, "R": 3, "D": 4}
PERF_NAMES = ["minstret", "load_use", "mul_use", "csr_use", "muldiv_busy", "mispredict_flush", "trap_mret_fencei",
              "icache_miss_cyc", "dcache_miss_cyc", "straddle", "other", "cond_branches", "mispredicts", "icache_stalls",
              "dcache_stalls"]


class HarnessError(Exception):
    pass


class NoHarness(HarnessError):
    """No answer to an ID read: the bitstream has no harness (HARNESS_EN = 0), or the decoder is off."""


class Nak(HarnessError):
    pass


def frame(op, addr, data=0):
    body = bytes([op, addr]) + (data & 0xFFFFFFFF).to_bytes(4, "little")
    return bytes([SYNC]) + body + kem.crc16(body).to_bytes(2, "little")


def parse_switches(text):
    """'SW1=1,SW2=0,SW5:3=3,BTNC=1' or a hex word '4000' -> (sw_mask, sw_value, btn_mask, btn_value). SW15 is never overridden.
    A named list overrides only what it names; a hex word takes SW0..SW14 and the five buttons (buttons released): the form for a test."""
    sm = sv = bm = bv = 0
    text = text.strip()
    if text.lower().startswith("0x") or all(c in "0123456789abcdefABCDEF" for c in text) and "=" not in text:
        v = int(text, 16)
        return 0x7FFF, v & 0x7FFF, 0x1F, 0            # a hex word is the whole input set: every switch except SW15, and the buttons released
    for item in filter(None, (t.strip() for t in text.split(","))):
        name, _, val = item.partition("=")
        name = name.strip().upper()
        val = int(val, 0)
        if name.startswith("SW"):
            hi, _, lo = name[2:].partition(":")
            hi = int(hi)
            lo = int(lo) if lo else hi
            if hi < lo or hi > 14:
                raise ValueError(f"{item}: switches are SW0..SW14 (SW15 is the LOCAL/REMOTE selector and is never overridden)")
            width = hi - lo + 1
            if val >> width:
                raise ValueError(f"{item}: value does not fit in {width} bit(s)")
            sm |= ((1 << width) - 1) << lo
            sv |= val << lo
        elif name.startswith("BTN") and name[3:] in BUTTONS:
            b = BUTTONS[name[3:]]
            bm |= 1 << b
            bv |= (val & 1) << b
        else:
            raise ValueError(f"unknown input {name!r} (SWn, SWa:b, BTNC/U/L/R/D)")
    return sm, sv, bm, bv


class Harness:
    def __init__(self, port, board=None, tries=None, reply_timeout=None):
        self.port, self.board = port, board
        streaming = getattr(port, "stream", False)       # the line carries the STFT stream (1 Mbaud): replies can collide with a frame start
        self.tries = tries or (12 if streaming else 3)
        self.reply_timeout = reply_timeout or getattr(port, "reply_timeout", 0.15 if streaming else 1.0)    # the simulation is slow: its transport asks for longer
        self.local = None            # the LOCAL flag of the last reply: True = SW15 up, the override is off
        self.attempts = 0            # attempts used by the last transaction
        self.retries = 0             # retries over the whole session

    # -- the wire --
    def _idle(self):
        self.port.idle()

    def _scan(self, timeout):
        """Slide a 9-byte window over the bytes coming back until it holds 3C + 8 bytes with a valid CRC (the line may carry the CPU's
        own output and the STFT stream as well)."""
        win = b""
        end = time.time() + timeout
        while True:
            left = end - time.time()
            if left <= 0:
                raise kem.Timeout()
            win += self.port.read(1, left)
            win = win[-9:]
            if len(win) == 9 and win[0] == SYNC and kem.crc16(win[1:7]) == int.from_bytes(win[7:9], "little"):
                return win

    def _xact(self, op, addr, data=0, want_reply=True):
        req = frame(op, addr, data)
        for attempt in range(self.tries):
            self.attempts = attempt + 1
            self._idle()
            self.port.write(req)
            if not want_reply:
                return None
            try:
                rep = self._scan(self.reply_timeout)
            except kem.Timeout:
                self.retries += 1
                continue
            self.local = bool(rep[2] & 0x80)
            if rep[1] == R_NAK:
                raise Nak(f"NAK: {NAK_WHY.get(rep[3], rep[3])}")
            return rep
        raise NoHarness("no reply from the harness")

    # -- registers --
    @staticmethod
    def _addr(reg):
        return REGS[reg.upper()] if isinstance(reg, str) else int(reg)

    def read(self, reg):
        rep = self._xact(OP_READ, self._addr(reg))
        return int.from_bytes(rep[3:7], "little")

    def write(self, reg, value):
        self._xact(OP_WRITE, self._addr(reg), value)

    def present(self):
        """True when a harness answers (an ID read), False for a bitstream without one."""
        try:
            return self.read("ID") == ID_VALUE
        except NoHarness:
            return False

    # -- the API of the shared tests (doc/test_harness.md, section 6) --
    def set_switches(self, mask, value, btn_mask=0, btn_value=0):
        """One atomic write each for the switches and the buttons: bit i comes from `value` where `mask` is 1, else from the board."""
        self.write("SW_OVR", (value & 0xFFFF) << 16 | (mask & 0xFFFF))
        if btn_mask or btn_value:
            self.write("BTN_OVR", (btn_value & 0x1F) << 16 | (btn_mask & 0x1F))

    def set_from_text(self, text):
        sm, sv, bm, bv = parse_switches(text)
        self.set_switches(sm, sv, bm, bv)
        return sm, sv, bm, bv

    def set_all(self, value):
        """Take every input: SW0..SW14 from `value`, the five buttons released (SW15 stays physical). What a test uses, so that the
        hands on a board (or the simulation's physical inputs) cannot change its stimulus (doc/test_harness.md, permitted differences)."""
        self.set_switches(FULL_SW_MASK, value, FULL_BTN_MASK, 0)

    def clear_switches(self):
        self.write("SW_OVR", 0)
        self.write("BTN_OVR", 0)

    def press(self, button, ms=200):
        b = BUTTONS[button.upper().replace("BTN", "")]
        self.write("BTN_OVR", (1 << (16 + b)) | (1 << b))
        time.sleep(ms / 1000)
        self.write("BTN_OVR", 0)

    def effective_inputs(self):
        return self.read("SW_EFF")

    def is_local(self):
        """True when SW15 is up: the override is stored but not applied (local control)."""
        self.read("STATUS")
        return bool(self.local)

    def soft_reset(self, settle=0.3):
        """Reset the SoC (not the harness) for 16 clocks. UART_EN is kept. The reply may be lost against the CPU's first output,
        so none is waited for: the caller waits for what the restarted program prints."""
        self._xact(OP_WRITE, REGS["CTRL"], 0x3, want_reply=False)
        time.sleep(settle)
        if hasattr(self.port, "flush_input"):
            self.port.flush_input()

    def hold(self, on=True):
        self.write("CTRL", 0x5 if on else 0x1)

    def snapshot(self):
        self.write("SNAP_CTRL", 1)
        gout, gin, cyc, st = (self.read(r) for r in ("SNAP_GPIO_OUT", "SNAP_GPIO_IN", "SNAP_CYCLE", "SNAP_STATUS"))
        perf = {n: self.read(f"SNAP_PERF{i}") for i, n in enumerate(PERF_NAMES)}
        return {"seq": self.read("SNAP_CTRL"), "leds": gout & 0xFFFF, "display": gout >> 16, "gpio_in": gin, "cycle": cyc,
                "in_reset": bool(st & 1), "boot_status": (st >> 2) & 3, "reply_dropped": bool(st & 16), "local": bool(st & 32),
                "perf": perf}

    def read_signature(self):
        return [self.read(f"MBOX{i}") for i in range(4)]

    def wait_result(self, timeout=30.0):
        """Poll the mailbox until MBOX0 is non-zero (the convention of a program that reports through it); returns the four words."""
        end = time.time() + timeout
        while time.time() < end:
            sig = self.read_signature()
            if sig[0]:
                return sig
            time.sleep(0.05)
        raise kem.Timeout()

    def load_program(self, image, addr=0x80004000):
        """Load a program image through the soak ROM's loader (the board object from soak.py)."""
        if self.board is None:
            raise HarnessError("load_program needs the soak loader (pass board=soak.Board)")
        self.board.load(addr, image)

    def counters(self):
        """The decoder's counters. false_triggers = triggers - frames_ok - 2: the reads of FRAMES_OK and TRIG_CNT are themselves triggers
        that were counted before their own frame executed (a sync byte that was not a good frame, or a damaged frame)."""
        e = self.read("ERR_CNT")
        ok, trig = self.read("FRAMES_OK"), self.read("TRIG_CNT")
        return {"bad_crc": e & 0xFFFF, "aborted": e >> 16, "frames_ok": ok, "triggers": trig, "false_triggers": trig - ok - 2,
                "ruler_clocks": self.read("RULER")}


# ---- transports (the soak's own, plus idle()) -------------------------------------------------------------------------

def stream_present(port, listen=0.15):
    """True when the line carries the STFT stream (its A5 5A sync bytes at 1 Mbaud): the port must already be at 1 Mbaud."""
    port.flush_input()
    buf, end = b"", time.time() + listen
    while time.time() < end:
        try:
            buf += port.read(1, 0.02)
        except kem.Timeout:
            pass
        if b"\xA5\x5A" in buf:
            return True
    return False


def open_port(target, port_path=None, **kw):
    """target 'board': the USB-UART (soak.Serial); 'sim': the board top level in Icarus with the harness built in.
    Board baud (kw baud=): 115200, 1000000, or "auto" (the default): 1 Mbaud when the STFT stream is on the line, else 115200.
    The harness answers at the rate of the host's frame. On the STFT build a reply at 115200 takes 0.8 ms of a 1.85 ms gap between
    stream frames and one starts in the reply about a quarter of the time (measured, doc/test_harness.md); at 1 Mbaud the reply is
    90 us and one in twenty is hit. The harness cannot see a stream frame start once its own reply has begun, so the client talks at
    the stream rate and retries (every request is idempotent): port.stream is set and Harness takes more tries and a shorter wait."""
    import soak
    if target == "sim":
        p = soak.Sim(kw.pop("workdir", os.path.join(ROOT, "build", "harness", "sim_work")), kw.pop("maxcycles", 400_000_000),
                     harness=True, **kw)
    else:
        baud = kw.pop("baud", "auto")
        p = soak.Serial(port_path or kem.DEFAULT_PORT, 1_000_000 if baud == "auto" else baud)
        p.idle = lambda: time.sleep(0.003)
        p.stream = baud == 1_000_000                    # asked for 1 Mbaud: the STFT build
        if baud == "auto":
            if stream_present(p):
                p.stream = True
            else:
                p.set_baud(115200)
    return p


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--port", default=kem.DEFAULT_PORT)
    ap.add_argument("--sim", action="store_true")
    ap.add_argument("--baud", default="auto", help="board: 115200, 1000000 or auto (1 Mbaud when the STFT stream is on the line)")
    ap.add_argument("cmd", choices=["read", "write", "snapshot", "sw", "soft-reset", "hold", "release", "status", "counters"])
    ap.add_argument("args", nargs="*")
    a = ap.parse_args()
    port = open_port("sim" if a.sim else "board", a.port, **({} if a.sim else {"baud": a.baud if a.baud == "auto" else int(a.baud)}))
    h = Harness(port)
    try:
        if a.cmd == "read":
            print(f"0x{h.read(a.args[0]):08x}")
        elif a.cmd == "write":
            h.write(a.args[0], int(a.args[1], 0))
        elif a.cmd == "snapshot":
            for k, v in h.snapshot().items():
                print(f"{k}: {v}")
        elif a.cmd == "sw":
            if a.args[0] == "clear":
                h.clear_switches()
            else:
                h.set_from_text(a.args[0])
            print("local control: SW15 is up, the override is stored but not applied" if h.is_local() else "override applied (SW15 down)")
        elif a.cmd == "soft-reset":
            h.soft_reset()
        elif a.cmd in ("hold", "release"):
            h.hold(a.cmd == "hold")
        elif a.cmd == "status":
            s = h.read("STATUS")
            print(f"in_reset={s & 1} boot_status={(s >> 2) & 3} reply_dropped={(s >> 4) & 1} local={(s >> 5) & 1}")
        elif a.cmd == "counters":
            print(h.counters())
    except HarnessError as e:
        sys.exit(f"harness: {e}")
    finally:
        port.close()


if __name__ == "__main__":
    main()
