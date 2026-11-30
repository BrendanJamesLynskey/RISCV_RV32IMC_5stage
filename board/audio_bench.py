#!/usr/bin/env python3
"""audio_bench.py — the UMC22 as a test instrument for the audio demos (_handoff/arm_prep/umc22_audio_test_plan.md, section 4).

Generate stimuli, play one on the card while recording two channels on the same device (one clock), and analyse the
recording: peak frequency, level (dBFS), THD, frequency response from a log sweep (Farina deconvolution), and the latency
between channel 1 (the reference) and channel 2 (the board) by cross-correlation. Results go to JSON.

  audio_bench.py gen   tone  --freq 1000 --level -20 --dur 3 -o tone.wav
  audio_bench.py gen   sweep --f1 20 --f2 20000 --dur 8 --level -20 -o sweep.wav     (writes sweep.json: its parameters)
  audio_bench.py gen   click -o click.wav [--level -6]
  audio_bench.py run   tone.wav -o rec.wav [--device plughw:CODEC] [--tail 1.0]       plays and records (needs the hardware)
  audio_bench.py analyse peak     rec.wav --channel 2 [--json out.json]
  audio_bench.py analyse response rec.wav --sweep sweep.json --channel 2 [--ref-channel 1]
  audio_bench.py analyse latency  rec.wav [--mode wave|envelope] [--max-ms 500]
  audio_bench.py selftest                                                        offline, on synthetic WAVs

Only 'run' opens the audio device (through aplay and arecord); everything else is offline. The card records 16 bit at
48 kHz, two channels; playback is 48 kHz, two channels (the stimulus goes to both)."""
import argparse, json, math, subprocess, sys, time, wave
import numpy as np

FS = 48000


# ---------------------------------------------------------------- WAV I/O
def write_wav(path, x, fs=FS):
    """x: float array (n,) or (n, ch), full scale = 1.0. Written as 16 bit."""
    x = np.atleast_2d(np.asarray(x, float).T).T if np.ndim(x) == 1 else np.asarray(x, float)
    if x.ndim == 1: x = x[:, None]
    q = np.clip(np.round(x * 32767), -32768, 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(q.shape[1]); w.setsampwidth(2); w.setframerate(fs)
        w.writeframes(q.tobytes())


def read_wav(path):
    with wave.open(path, "rb") as w:
        n, ch, sw, fs = w.getnframes(), w.getnchannels(), w.getsampwidth(), w.getframerate()
        raw = w.readframes(n)
    assert sw == 2, "16-bit WAV expected"
    return np.frombuffer(raw, "<i2").reshape(-1, ch).astype(float) / 32768.0, fs


# ---------------------------------------------------------------- generators
def dbfs(level):  # amplitude (peak) from dBFS
    return 10 ** (level / 20)


def gen_tone(freq, level, dur, fs=FS, fade=0.02):
    t = np.arange(int(dur * fs)) / fs
    x = dbfs(level) * np.sin(2 * np.pi * freq * t)
    n = int(fade * fs)
    w = np.ones_like(x); w[:n] = np.sin(np.linspace(0, np.pi / 2, n)); w[-n:] = w[:n][::-1]
    return x * w


def gen_sweep(f1, f2, dur, level, fs=FS):
    """Farina's exponential sweep; returns (x, params)."""
    T = dur
    K = 2 * math.pi * f1 * T / math.log(f2 / f1)
    L = T / math.log(f2 / f1)
    t = np.arange(int(T * fs)) / fs
    x = dbfs(level) * np.sin(K * (np.exp(t / L) - 1))
    return x, dict(kind="log_sweep", f1=f1, f2=f2, dur=dur, level=level, fs=fs, K=K, L=L)


def gen_click(level=-6, fs=FS, width_ms=0.5, lead=0.5, tail=0.5):
    n = max(2, int(width_ms * 1e-3 * fs))
    pulse = dbfs(level) * np.hanning(n + 2)[1:-1]
    return np.concatenate([np.zeros(int(lead * fs)), pulse, np.zeros(int(tail * fs))])


# ---------------------------------------------------------------- the hardware (the only part that opens the device)
def play_record(wav_in, wav_out, device="plughw:CODEC", tail=1.0, rate=FS):
    x, fs = read_wav(wav_in)
    dur = len(x) / fs + tail
    rec = subprocess.Popen(["arecord", "-D", device, "-c", "2", "-r", str(rate), "-f", "S16_LE", "-d", str(math.ceil(dur)), wav_out])
    time.sleep(0.3)
    subprocess.run(["aplay", "-D", device, wav_in], check=True)
    rec.wait()


# ---------------------------------------------------------------- analysis
def peak_freq(x, fs=FS):
    """Peak frequency by a Blackman-Harris spectrum with parabolic interpolation on the log magnitude."""
    w = np.blackman(len(x)) if len(x) < 8 else np.kaiser(len(x), 14)
    S = np.abs(np.fft.rfft(x * w))
    k = int(np.argmax(S[1:])) + 1
    a, b, c = np.log(S[k - 1] + 1e-30), np.log(S[k] + 1e-30), np.log(S[k + 1] + 1e-30) if k + 1 < len(S) else np.log(S[k] + 1e-30)
    d = 0.5 * (a - c) / (a - 2 * b + c) if (a - 2 * b + c) != 0 else 0.0
    return (k + d) * fs / len(x), S, w


def analyse_tone(x, fs=FS, nharm=5):
    x = x - np.mean(x)
    f0, S, w = peak_freq(x, fs)
    N = len(x)
    df = fs / N
    half = 6        # bins either side (the Kaiser window's main lobe)
    def band(f):
        k = int(round(f / df))
        lo, hi = max(1, k - half), min(len(S) - 1, k + half + 1)
        return float(np.sum(S[lo:hi] ** 2))
    p1 = band(f0)
    ph = [band(h * f0) for h in range(2, nharm + 1) if h * f0 < fs / 2 - 10 * df]
    thd = math.sqrt(sum(ph) / p1) if p1 > 0 else float("nan")
    rms = float(np.sqrt(np.mean(x ** 2)))
    return dict(peak_hz=round(float(f0), 3), rms_dbfs=round(20 * math.log10(rms + 1e-12), 2),
                peak_dbfs=round(20 * math.log10(float(np.max(np.abs(x))) + 1e-12), 2),
                thd_percent=round(100 * thd, 4), thd_db=round(20 * math.log10(thd + 1e-12), 2),
                harmonics_db=[round(10 * math.log10(p / p1 + 1e-30), 1) for p in ph])


def farina_ir(y, sweep):
    """Impulse response from a recorded exponential sweep: y convolved with the inverse sweep (time-reversed, with a
    -6 dB/octave amplitude fall so the result is flat). Returns (ir, index of the linear impulse)."""
    f1, f2, T, fs, L = sweep["f1"], sweep["f2"], sweep["dur"], sweep["fs"], sweep["L"]
    x, _ = gen_sweep(f1, f2, T, 0.0, fs)
    t = np.arange(len(x)) / fs
    inv = x[::-1] * np.exp(-t / L)
    n = len(y) + len(inv)
    nf = 1 << (n - 1).bit_length()
    ir = np.fft.irfft(np.fft.rfft(y, nf) * np.fft.rfft(inv, nf), nf)[:n]
    return ir, len(x) - 1


def _ir_spectrum(y, sweep, pre_ms, post_ms):
    ir, i0 = farina_ir(y, sweep)
    fs = sweep["fs"]
    lo = max(0, i0 - int(0.05 * fs))
    k = int(np.argmax(np.abs(ir[lo:i0 + int(0.5 * fs)]))) + lo
    a, b = k - int(pre_ms * 1e-3 * fs), k + int(post_ms * 1e-3 * fs)
    h = ir[a:b].copy()
    n = int(len(h) * 0.2)
    h[-n:] *= np.hanning(2 * n)[n:]                      # fade the tail out
    return np.fft.rfft(h, 1 << 16), k - i0


def response_from_sweep(y, sweep, pre_ms=5.0, post_ms=100.0, points=None):
    """Transfer function from the sweep as played to y, in dB (0 dB: y is the sweep itself). y: the recorded channel,
    starting at the moment the sweep starts (the delay shows up in delay_ms). The harmonics of a nonlinear system arrive
    before the linear impulse and are cut off by the window."""
    fs = sweep["fs"]
    x, _ = gen_sweep(sweep["f1"], sweep["f2"], sweep["dur"], sweep["level"], fs)
    H, delay = _ir_spectrum(y, sweep, pre_ms, post_ms)
    H0, _ = _ir_spectrum(x, sweep, pre_ms, post_ms)
    f = np.fft.rfftfreq(1 << 16, 1 / fs)
    mag = 20 * np.log10(np.abs(H) + 1e-20) - 20 * np.log10(np.abs(H0) + 1e-20)
    pts = points or [20, 31.5, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 12500, 16000, 20000]
    pts = [p for p in pts if sweep["f1"] <= p <= sweep["f2"]]
    return dict(delay_ms=round(delay / fs * 1000, 3), response_db={str(p): round(float(np.interp(p, f, mag)), 2) for p in pts},
                f=f, mag=mag)


def latency(ref, dut, fs=FS, max_ms=500.0, mode="wave"):
    """Lag of dut behind ref, in ms (positive: the board is later), by cross-correlation with parabolic refinement."""
    ref, dut = np.asarray(ref, float), np.asarray(dut, float)
    if mode == "envelope":
        k = max(1, int(1e-3 * fs))
        sm = lambda v: np.convolve(np.abs(v), np.ones(k) / k, "same")
        ref, dut = sm(ref), sm(dut)
    ref = ref - ref.mean(); dut = dut - dut.mean()
    n = len(ref) + len(dut)
    nf = 1 << (n - 1).bit_length()
    cc = np.fft.irfft(np.fft.rfft(dut, nf) * np.conj(np.fft.rfft(ref, nf)), nf)
    lags = np.concatenate([np.arange(0, int(max_ms * 1e-3 * fs) + 1), np.arange(-int(max_ms * 1e-3 * fs), 0)])
    vals = cc[lags]
    j = int(np.argmax(vals)); lag = int(lags[j])
    if 0 < lag < nf - 1:
        a, b, c = cc[lag - 1], cc[lag], cc[lag + 1]
        d = 0.5 * (a - c) / (a - 2 * b + c) if (a - 2 * b + c) != 0 else 0.0
    else:
        d = 0.0
    peak = float(cc[lag] / (np.linalg.norm(ref) * np.linalg.norm(dut) + 1e-30))
    return dict(latency_ms=round((lag + d) / fs * 1000, 4), correlation=round(peak, 4), mode=mode)


# ---------------------------------------------------------------- self test (offline)
def selftest():
    fs = FS
    res = {}
    # 1. a 1 kHz tone at -20 dBFS peak with 1 % third harmonic, 3 s
    t = np.arange(3 * fs) / fs
    amp = dbfs(-20)
    x = amp * (np.sin(2 * np.pi * 1000.3 * t) + 0.01 * np.sin(2 * np.pi * 3000.9 * t + 1.0))
    r = analyse_tone(x)
    assert abs(r["peak_hz"] - 1000.3) < 0.2, r
    assert abs(r["rms_dbfs"] - (-20 - 3.01)) < 0.1, r
    assert abs(r["thd_percent"] - 1.0) < 0.1, r
    res["tone"] = r
    # 2. a log sweep through a synthetic system: a one-pole low-pass at 3 kHz, 5 ms delay, and a little second-harmonic distortion
    sw, par = gen_sweep(20, 20000, 6.0, -12, fs)
    pad = np.concatenate([np.zeros(int(0.3 * fs)), sw, np.zeros(fs)])        # the recording starts 0.3 s before the sweep
    from numpy.fft import rfft, irfft
    def system(v):
        V = rfft(v)
        f = np.fft.rfftfreq(len(v), 1 / fs)
        H = 1 / (1 + 1j * f / 3000.0) * np.exp(-2j * np.pi * f * 0.005)
        y = irfft(V * H, len(v))
        return y + 0.02 * y ** 2          # 2nd-order distortion: must not appear in the linear response
    y = system(pad)
    rr = response_from_sweep(y, par)
    for fq, want in ((125, 0.0), (1000, -0.46), (4000, -4.44), (8000, -9.09)):
        # the response is relative to the sweep's own level; distortion adds a small DC-ish term, so allow 0.6 dB
        got = rr["response_db"].get(str(fq))
        if got is None: continue
        assert abs(got - want) < 0.6, (fq, got, want)
    assert abs(rr["delay_ms"] - 305.0) < 0.3, rr["delay_ms"]       # 0.3 s of lead-in plus the 5 ms of the system
    res["sweep"] = {k: rr[k] for k in ("delay_ms", "response_db")}
    # 3. latency by cross-correlation: a click and the same click 13.37 ms later, plus noise
    c = gen_click(-6, fs)
    rng = np.random.default_rng(1)
    d = int(round(0.01337 * fs))
    ch1 = c + 0.001 * rng.standard_normal(len(c))
    ch2 = np.concatenate([np.zeros(d), c])[:len(c)] * 0.3 + 0.001 * rng.standard_normal(len(c))
    lat = latency(ch1, ch2, fs)
    assert abs(lat["latency_ms"] - 13.37) < 0.05, lat
    # envelope mode: the board's marker is a different waveform (a burst of 4.9 kHz) at the same instant + 7.5 ms
    n = int(0.0015 * fs)
    burst = np.zeros(len(c)); i0 = int(0.5 * fs) + int(0.0075 * fs)
    burst[i0:i0 + n] = 0.5 * np.sign(np.sin(2 * np.pi * 4900 * np.arange(n) / fs))
    lat2 = latency(ch1, burst, fs, mode="envelope")
    assert abs(lat2["latency_ms"] - 7.5) < 1.0, lat2
    res["latency_wave"] = lat; res["latency_envelope"] = lat2
    # 4. WAV round trip
    import os, tempfile
    p = os.path.join(tempfile.mkdtemp(), "t.wav")
    write_wav(p, np.stack([ch1, ch2], axis=1) * 0.5, fs)
    z, fz = read_wav(p)
    assert fz == fs and z.shape == (len(c), 2) and abs(z[:, 0] - ch1 * 0.5).max() < 2e-4
    res["wav_roundtrip"] = "ok"
    return res


# ---------------------------------------------------------------- CLI
def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("gen"); g.add_argument("kind", choices=["tone", "sweep", "click"]); g.add_argument("-o", required=True)
    g.add_argument("--freq", type=float, default=1000); g.add_argument("--f1", type=float, default=20); g.add_argument("--f2", type=float, default=20000)
    g.add_argument("--dur", type=float, default=3.0); g.add_argument("--level", type=float, default=-20)
    r = sub.add_parser("run"); r.add_argument("wav"); r.add_argument("-o", required=True)
    r.add_argument("--device", default="plughw:CODEC"); r.add_argument("--tail", type=float, default=1.0)
    an = sub.add_parser("analyse"); an.add_argument("what", choices=["peak", "response", "latency"]); an.add_argument("wav")
    an.add_argument("--channel", type=int, default=2); an.add_argument("--ref-channel", type=int, default=1)
    an.add_argument("--sweep"); an.add_argument("--mode", default="wave"); an.add_argument("--max-ms", type=float, default=500)
    an.add_argument("--json"); an.add_argument("--skip", type=float, default=0.2, help="seconds skipped at the start (tone analysis)")
    sub.add_parser("selftest")
    a = ap.parse_args(argv)
    if a.cmd == "gen":
        if a.kind == "tone": write_wav(a.o, np.stack([gen_tone(a.freq, a.level, a.dur)] * 2, 1))
        elif a.kind == "sweep":
            x, p = gen_sweep(a.f1, a.f2, a.dur, a.level); write_wav(a.o, np.stack([x, x], 1))
            json.dump(p, open(a.o.rsplit(".", 1)[0] + ".json", "w"), indent=1)
        else: c = gen_click(a.level); write_wav(a.o, np.stack([c, c], 1))
        print("wrote", a.o); return 0
    if a.cmd == "run":
        play_record(a.wav, a.o, a.device, a.tail); print("recorded", a.o); return 0
    if a.cmd == "selftest":
        out = selftest(); print(json.dumps(out, indent=1, default=str)); print("SELFTEST PASS"); return 0
    x, fs = read_wav(a.wav)
    ch = x[:, a.channel - 1]
    if a.what == "peak":
        out = analyse_tone(ch[int(a.skip * fs):], fs)
    elif a.what == "response":
        sw = json.load(open(a.sweep)); out = response_from_sweep(ch, sw); out.pop("f"); out.pop("mag")
    else:
        out = latency(x[:, a.ref_channel - 1], ch, fs, a.max_ms, a.mode)
    out["file"] = a.wav; out["channel"] = a.channel
    print(json.dumps(out, indent=1))
    if a.json: json.dump(out, open(a.json, "w"), indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
