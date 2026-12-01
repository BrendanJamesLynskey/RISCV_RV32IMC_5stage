#!/usr/bin/env python3
"""test_shared.py — one test, two targets (REQ-TH-15, doc/test_harness.md section "One test, two targets").

    tests/harness/test_shared.py --target sim                  # the board top level in Icarus, harness built in (CI)
    tests/harness/test_shared.py --target board --port <tty>   # the Nexys A7 with a HARNESS_EN=1 bitstream loaded
    options: --only override,soak,stft   --soak-count N   --stft-port /dev/ttyUSB1

The three tests are written once; only the transport differs (harness.open_port):
  override  set a mask and value, read SW_EFF and the snapshot, clear, confirm the physical inputs are back; SW15 up reports LOCAL
  soak      override SW14 (all other inputs low), soft reset, load and run N programs, 0 mismatch and 0 hang against Spike (soak.py --switches --soft-reset)
  stft      override SW0, SW1 and SW5:3 (all other inputs low) so the on-chip tone plays, read the stream's frames, the peak is the commanded tone within
            one bin (76.3 Hz). Sim: the STFT top level (fpga/audio/test/run_stft_harness.sh); board: the stream port.
Ownership rule: a test that needs an input takes every overridable input (SW0..SW14 and the buttons, Harness.set_all or a hex word),
because on the board the physical inputs are whatever the hands left (a raised SW2 turned the commanded 3000 Hz tone into the chirp)
and the simulation's are 0. check_safety.py enforces it. The override test is the exception: it measures the physical inputs.
Where the target differs is named below and in doc/test_harness.md (permitted differences): the simulation sets the physical
inputs itself, the board's are whatever the hands left; the soak runs fewer programs in simulation.
Exit status 0: every test selected passed (a test that cannot run, e.g. SW15 up on the board, is reported SKIP and fails the run
unless --allow-skip).
"""
import argparse
import json
import os
import random
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "board", "harness"))
sys.path.insert(0, os.path.join(ROOT, "board", "soak"))
import harness  # noqa: E402

TONE_HZ = [250, 500, 1000, 2000, 3000, 4000, 6000, 8000]       # SW5:3 (board/sw/stft.c)
BIN_HZ = 39062.5 / 512
results = []


def report(name, ok, text):
    results.append((name, ok))
    print(f"  {'PASS' if ok else 'FAIL' if ok is False else 'SKIP'} {name}: {text}")


def test_override(target, port, h):
    sim = target == "sim"
    if sim:      # target-specific: Physical inputs
        port.set_physical(0x0000)                        # SW15 down (REMOTE), nothing else up
        time.sleep(0.2)
    if not h.present():
        return report("override", False, "no harness answers (ID read failed): the bitstream has no HARNESS_EN=1")
    h.clear_switches()
    if h.is_local():
        return report("override", None, "SW15 is up: local control; the override is stored but not applied. Put SW15 down and rerun")
    phys = h.effective_inputs()                          # no override: this is what the board's hands (or the simulation) hold
    rng = random.Random(1)
    ok, why = True, []
    # (1) the example of the specification: SW1 and SW2 forced high
    h.set_switches(0x0006, 0x0006)
    eff = h.effective_inputs()
    want = (phys & ~0x0006) | 0x0006
    if eff != want:
        ok = False
        why.append(f"SW1+SW2 forced: SW_EFF 0x{eff:05x}, expected 0x{want:05x}")
    snap = h.snapshot()
    if snap["gpio_in"] != eff or snap["local"]:
        ok = False
        why.append(f"snapshot GPIO_IN 0x{snap['gpio_in']:05x} (local {snap['local']}) does not match SW_EFF 0x{eff:05x}")
    # (2) random mask/value, SW15 never overridden
    for _ in range(6):
        m, v = rng.getrandbits(15), rng.getrandbits(15)
        h.set_switches(m, v)
        want = (phys & ~m & 0x7FFF) | (v & m) | (phys & 0x8000)
        want |= phys & 0x1F0000                          # buttons untouched
        eff = h.effective_inputs()
        if eff != want:
            ok = False
            why.append(f"mask 0x{m:04x} value 0x{v:04x}: SW_EFF 0x{eff:05x}, expected 0x{want:05x}")
            break
    # (3) a button, held through BTN_OVR and released
    h.write("BTN_OVR", 0x0001_0001)
    if (h.effective_inputs() >> 16) & 1 != 1:
        ok = False
        why.append("BTN_OVR did not hold button C")
    # (4) clear: the physical inputs come back
    h.clear_switches()
    eff = h.effective_inputs()
    if eff != phys:
        ok = False
        why.append(f"after clear SW_EFF 0x{eff:05x}, physical was 0x{phys:05x}")
    # (5) SW15 up = LOCAL (the simulation can flip it; on the board it is a hand)
    if sim:      # target-specific: Physical inputs
        h.set_switches(0x0006, 0x0006)
        port.set_physical(0x8000)
        time.sleep(0.2)
        eff = h.effective_inputs()
        if not h.local or eff != 0x8000:
            ok = False
            why.append(f"SW15 up: LOCAL flag {h.local}, SW_EFF 0x{eff:05x} (expected the physical 0x08000)")
        port.set_physical(0x0000)
        time.sleep(0.2)
        h.clear_switches()
    report("override", ok, "set/read/snapshot/clear matched the model (physical 0x%05x)" % phys if ok else "; ".join(why))


def test_soak(target, port_path, count):
    log = os.path.join(ROOT, "build", "harness", f"soak_{target}.jsonl")
    os.makedirs(os.path.dirname(log), exist_ok=True)
    if os.path.exists(log):
        os.remove(log)
    argv = [sys.executable, os.path.join(ROOT, "board", "soak", "soak.py"), "--count", str(count), "--switches", "0x4000", "--soft-reset",
            "--harness-poll", "--log", log, "--fail-dir", os.path.join(ROOT, "build", "harness", f"soak_fail_{target}")]
    argv += ["--sim"] if target == "sim" else ["--port", port_path]
    p = subprocess.run(argv, capture_output=True, text=True)
    sys.stdout.write("".join("    | " + l + "\n" for l in (p.stdout + p.stderr).splitlines()[-8:]))
    recs = [json.loads(l) for l in open(log)] if os.path.exists(log) else []
    match = sum(1 for r in recs if r.get("status") == "match")
    bad = len(recs) - match
    report("soak", p.returncode == 0 and match == count and bad == 0,
           f"{match} of {count} programs match Spike, {bad} mismatch/hang/error; harness counters {recs[-1].get('harness') if recs else None}")


def test_stft(target, port_path, stft_port, code=4, variant="tone"):
    """variant: tone (SW0 up, Xbrvdsp build, fixed tone), plain (SW0 down, plain RV32IMC build), chirp (SW0, SW1, SW2: 200 Hz to 8 kHz sweep).
    The simulation runs the tone variant only (fpga/audio/test/run_stft_harness.sh)."""
    want_hz = TONE_HZ[code]
    name = "stft" if variant == "tone" else f"stft-{variant}"
    sw = {"tone": 0x1 | 0x2, "plain": 0x2, "chirp": 0x1 | 0x2 | 0x4}[variant] | (0 if variant == "chirp" else code << 3)
    if target == "sim":      # target-specific: Observability
        if variant != "tone":
            return report(name, None, "the board runs this variant only")
        p = subprocess.run([os.path.join(ROOT, "fpga", "audio", "test", "run_stft_harness.sh"), str(code)], capture_output=True, text=True)
        tail = (p.stdout + p.stderr).strip().splitlines()[-3:]
        sys.stdout.write("".join("    | " + l + "\n" for l in tail))
        return report("stft", p.returncode == 0, f"harness set SW0, SW1, SW5:3={code}; the stream's peak is {want_hz} Hz within one bin and bit-exact against the model")
    import serial
    sys.path.insert(0, os.path.join(ROOT, "board"))
    import stft_frames as SF
    port = harness.open_port("board", port_path)
    try:
        h = harness.Harness(port)
        if not h.present():
            return report(name, False, "no harness answers on the CPU's UART")
        h.set_all(sw)                                  # SW0, SW1, SW5:3 = code (variant: see above); every other switch low, buttons released (the hands are not trusted)
        if h.is_local():
            return report(name, None, "SW15 is up: local control; put SW15 down and rerun")
    finally:
        port.close()
    ser = serial.Serial(stft_port, 1_000_000, timeout=0.2)
    buf, frames, end = bytearray(), [], time.time() + (6 if variant == "chirp" else 8)     # the chirp is read for 6 s: it sweeps slowly
    ser.reset_input_buffer()
    while time.time() < end and (variant == "chirp" or len(frames) < 10):
        buf += ser.read(4096)
        if variant != "chirp":
            frames = list(SF.frames(bytes(buf)))
    if variant == "chirp":
        frames = list(SF.frames(bytes(buf)))
    ser.close()
    if len(frames) < 4:
        return report(name, False, f"only {len(frames)} stream frames read from {stft_port}")
    body = frames[2:]
    peaks = [hd["peak_hz"] for hd, _ in body]
    dsp = all(bool(hd["flags"] & 1) == (variant != "plain") for hd, _ in body)
    if variant == "chirp":
        ok = dsp and all(hd["flags"] & 4 and hd["flags"] & 8 for hd, _ in body) and max(peaks) - min(peaks) > 1000
        return report(name, ok, f"SW0, SW1, SW2 commanded; {len(frames)} frames, peaks {min(peaks)}..{max(peaks)} Hz (a sweep), flags dsp+tone+chirp "
                                f"{'set' if ok else 'wrong or no sweep'}")
    ok = all(abs(pk - want_hz) <= 76.3 for pk in peaks) and dsp and all(hd["flags"] & 4 and not hd["flags"] & 8 for hd, _ in body)
    report(name, ok, f"commanded {want_hz} Hz (SW5:3={code}, {'Xbrvdsp' if variant == 'tone' else 'plain RV32IMC'}); {len(frames)} frames, peaks "
                     f"{sorted(set(peaks))} Hz, flags {'as commanded' if ok else 'wrong or peak out of one bin'}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--target", choices=["sim", "board"], required=True)
    ap.add_argument("--port", default=harness.kem.DEFAULT_PORT)
    ap.add_argument("--stft-port", default=os.environ.get("BRV32P_STFT_PORT", "/dev/ttyUSB1"))
    ap.add_argument("--stft-variants", default="tone", help="board: tone (default), plain, chirp, comma separated")
    ap.add_argument("--only", default="override,soak,stft")
    ap.add_argument("--soak-count", type=int, default=None, help="programs (default: 3 in simulation, 20 on the board)")
    ap.add_argument("--allow-skip", action="store_true")
    a = ap.parse_args()
    want = a.only.split(",")
    print(f"== shared harness tests, target {a.target} ==")
    if "override" in want:
        port = harness.open_port(a.target, a.port, **({"sw": 0} if a.target == "sim" else {}))
        try:
            test_override(a.target, port, harness.Harness(port))
        finally:
            port.close()
    if "soak" in want:     # target-specific: Speed and program size
        test_soak(a.target, a.port, a.soak_count or (3 if a.target == "sim" else 20))
    if "stft" in want:
        for v in a.stft_variants.split(","):
            test_stft(a.target, a.port, a.stft_port, variant=v)
    failed = [n for n, ok in results if ok is False or (ok is None and not a.allow_skip)]
    print(f"== {len([1 for _, ok in results if ok])} passed, {len(failed)} failed or skipped: {', '.join(failed) or 'none'} ==")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
