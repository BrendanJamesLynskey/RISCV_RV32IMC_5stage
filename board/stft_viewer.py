#!/usr/bin/env python3
"""Live spectrogram of the STFT demo over the board's USB serial port (no monitor needed). Shows both views: the STFT
(linear frequency, 76.3 Hz per bin, 0..9.77 kHz) and the CQT (note names), chosen by the stream's flags.
  board/stft_viewer.py                       open /dev/ttyUSB1 (the FT2232's second port; see --list) at 1 Mbaud and plot
  board/stft_viewer.py --port /dev/ttyUSB1 --baud 1000000
  board/stft_viewer.py --list                list serial ports
  board/stft_viewer.py --replay stream.bin   replay a captured file (or the simulation's *_stream.txt with --sim-text)
  board/stft_viewer.py --replay F --save out.png   headless: render the last 512 columns to a PNG and exit
  board/stft_viewer.py ... --record capture.bin    also save the raw bytes
Needs pyserial (live only), numpy and matplotlib. The stream format is in stft_frames.py and doc/stft_demo.md."""
import argparse, sys, time, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import stft_frames as SF

BIN_HZ = 39062.5 / 512
COLS = 512
CQT_FMIN, CQT_BPO = 110.0, 12
NOTES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def note_name(f):
    n = int(round(12 * np.log2(f / 440.0))) + 69
    return f"{NOTES[n % 12]}{n // 12 - 1}"


class Spectrogram:
    def __init__(self):
        self.img = np.zeros((128, COLS), np.uint8)
        self.last = None
        self.n = 0
        self.t0 = time.time()
        self.times = []

    def push(self, hdr, levels):
        self.img = np.roll(self.img, -1, axis=1)
        col = np.zeros(128, np.uint8)
        col[:len(levels)] = levels
        self.img[:, -1] = col
        self.last = hdr
        self.n += 1
        self.times.append(time.time())
        self.times = self.times[-100:]

    def fps(self):
        return (len(self.times) - 1) / (self.times[-1] - self.times[0]) if len(self.times) > 2 and self.times[-1] > self.times[0] else 0.0

    def text(self):
        h = self.last
        if not h:
            return "waiting for frames"
        view = "CQT" if h["flags"] & 2 else "STFT"
        src = "chirp" if h["flags"] & 8 else "tone" if h["flags"] & 4 else "mic"
        return (f"{view}   peak {h['peak_hz']} Hz" + (f" ({note_name(h['peak_hz'])})" if h["peak_hz"] > 20 else "") +
                f"   build {'Xbrvdsp' if h['flags'] & 1 else 'plain'}   {h['cycles']} cycles/frame   CPU {h['load_pct']} %"
                f"   stream {self.fps():.0f} fps   source {src}   clip {h['clip']}" + ("   DROPPED" if h['flags'] & 32 else ""))


def axis_for(view_cqt, nbins):
    """Tick positions (bin index) and labels for the vertical axis."""
    if view_cqt:
        idx = list(range(0, 121, 24))                # the stream has two entries per semitone: 24 per octave
        return idx, [f"{note_name(CQT_FMIN * 2 ** (i / 24))} {CQT_FMIN * 2 ** (i / 24):.0f} Hz" for i in idx]
    ks = list(range(0, 10, 2))
    return [k * 1000 / BIN_HZ for k in ks], [f"{k} kHz" for k in ks]


def feed_bytes(buf, spec):
    fr = SF.take(buf)
    for hdr, lv in fr:
        spec.push(hdr, lv)
    return len(fr)


def replay_bytes(path, sim_text):
    return SF.read_sim_stream(path) if sim_text else open(path, "rb").read()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", default="/dev/ttyUSB1"); ap.add_argument("--baud", type=int, default=1000000)
    ap.add_argument("--list", action="store_true"); ap.add_argument("--replay"); ap.add_argument("--sim-text", action="store_true")
    ap.add_argument("--save"); ap.add_argument("--record")
    a = ap.parse_args()
    if a.list:
        from serial.tools import list_ports
        for p in list_ports.comports(): print(p.device, p.description)
        return
    import matplotlib
    if a.save: matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    spec = Spectrogram()
    if a.replay:
        data = replay_bytes(a.replay, a.sim_text)
        for hdr, lv in SF.frames(data): spec.push(hdr, lv)
        spec.times = [i / 305.176 for i in range(len(spec.times))]      # a replay: the stream's own frame rate
    fig, ax = plt.subplots(figsize=(12, 6))
    im = ax.imshow(spec.img, origin="lower", aspect="auto", cmap="inferno", vmin=0, vmax=255, interpolation="nearest")
    title = ax.set_title(spec.text(), fontsize=9)
    ax.set_xlabel("time (newest at the right; 305 columns per second in the STFT view)")
    ax.set_ylabel("frequency")
    def relabel():
        cq = bool(spec.last and spec.last["flags"] & 2)
        t, l = axis_for(cq, spec.last["nbins"] if spec.last else 128)
        ax.set_yticks(t); ax.set_yticklabels(l)
    relabel()
    if a.save:
        im.set_data(spec.img); title.set_text(spec.text()); relabel(); fig.savefig(a.save, dpi=100); print("wrote", a.save); return
    import serial
    ser = serial.Serial(a.port, a.baud, timeout=0)
    rec = open(a.record, "wb") if a.record else None
    buf = bytearray()
    plt.ion(); plt.show(block=False)
    last_draw = 0
    try:
        while plt.fignum_exists(fig.number):
            chunk = ser.read(8192)
            if chunk:
                if rec: rec.write(chunk)
                buf += chunk
                feed_bytes(buf, spec)
            if time.time() - last_draw > 0.05:
                im.set_data(spec.img); title.set_text(spec.text()); relabel()
                fig.canvas.draw_idle(); fig.canvas.flush_events(); last_draw = time.time()
            else:
                plt.pause(0.005)
    finally:
        ser.close()
        if rec: rec.close()


if __name__ == "__main__":
    main()
