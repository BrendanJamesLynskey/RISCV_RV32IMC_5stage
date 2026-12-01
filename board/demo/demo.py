#!/usr/bin/env python3
"""demo.py — the BRV32P board demo menu (doc/demo_runbook.md).

    board/demo/demo.py --list                 the menu: what each demo shows, the requirements it demonstrates
    board/demo/demo.py --show D7              everything about one entry (setup, commands, what to look at, expected result)
    board/demo/demo.py --only D7 [--dry-run]  load the bitstream, run the host command, print PASS or FAIL
    board/demo/demo.py --only D0 --sim        the simulation route (no board, no bitstream)
    board/demo/demo.py --check                every file, script and requirement id a menu entry names exists
    board/demo/demo.py --only SOAK --harness  use the harness bitstream (HARNESS_EN=1) and set the entry's switches through it
    board/demo/demo.py --only STFT --harness --switches "SW0=1,SW1=1,SW5:3=4"   the switches by name (or a hex word), applied after the load
    board/demo/demo.py --harness-check [override,soak,stft]  the harness acceptance tests on the loaded bitstream (tests/harness/test_shared.py --target board)

Each entry loads its bitstream into the configuration SRAM over JTAG (board/program_sram.tcl: volatile, never flash, only
the cable of the owner's board), runs its host command and compares the output with the expected result. --dry-run prints
the commands and runs nothing. Bitstreams come from $BRV32P_DEMO_BITS (default: build/ in the repo, where the build scripts
put them); an entry whose bitstream is missing is reported SKIP with the command that builds it, not FAIL.
Environment: BRV32P_DEMO_BITS (bitstream directory), BRV32P_PORT (the board's UART, default the by-id path of the
owner's cable), BRV32P_STFT_PORT (the STFT stream, default /dev/ttyUSB1), VIVADO (the vivado binary).
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SPEC = os.path.join(ROOT, "doc", "specification.md")
WORK = os.path.join(ROOT, "build", "demo")
PORT = os.environ.get("BRV32P_PORT", "/dev/serial/by-id/usb-Digilent_Digilent_USB_Device_210292AE3B73-if01-port0")
STFT_PORT = os.environ.get("BRV32P_STFT_PORT", "/dev/ttyUSB1")
PY = sys.executable or "python3"
# the harness (doc/test_harness.md): with --harness an entry loads its HARNESS_EN=1 bitstream and sets its switches through the UART,
# so it runs with no hand on a switch; --switches overrides the entry's own switch set. SW15 up = LOCAL: the harness' override is off.
OPTS = {"harness": False, "switches": None}
H_BITS = {"soak_fixed": "soak_h", "stft": "stft_h", "dash": "dash_h"}

# ---- bitstreams: key -> file name in the demo directory, a fallback inside build/, how to rebuild ------------------------
# Every one is a full Vivado run (about 11 to 15 minutes; `updatemem` bitstreams do not run: doc/board_bringup.md). Take a
# heavy slot first and run under systemd-run --user --scope -p MemoryMax=8G. Build in a worktree at the commit named.
BITS = {
    "bringup": dict(file="bringup.bit", alt="build/bringup/nexys_a7.bit", commit="main",
                    build=["board/sw/build.sh bringup",
                           "vivado -mode batch -source scripts/vivado_board.tcl -tclargs board/sw/build/bringup.hex build/bringup"]),
    "dash": dict(file="dash.bit", alt="build/dash/nexys_a7.bit", commit="main",
                 build=["board/sw/build.sh menu",
                        "vivado -mode batch -source scripts/vivado_board.tcl -tclargs board/sw/build/menu.hex build/dash"]),
    "kem_ext": dict(file="kem_board_ext_d9138f3.bit", alt="build/kem_ext/nexys_a7.bit", commit="d9138f3",
                    build=["fpga/kem/build.sh ext",
                           "vivado -mode batch -source scripts/vivado_board.tcl -tclargs fpga/kem/build/kem_ext.hex build/kem_ext"]),
    "secboot_good": dict(file="secboot_good.bit", alt="build/secboot_good/nexys_a7.bit", commit="main",
                         build=["fpga/secboot/vivado_secboot.sh good"]),
    "secboot_tampered": dict(file="secboot_tampered.bit", alt="build/secboot_tampered/nexys_a7.bit", commit="main",
                             build=["fpga/secboot/vivado_secboot.sh tampered"]),
    "soak_bug4": dict(file="soak_bug4_prefix_1ddd85a.bit", alt=None, commit="1ddd85a (the core before the fix 0e0b32c)",
                      build=["git worktree add ../_wt_soak_bug4 1ddd85a", "cd ../_wt_soak_bug4 && board/soak/vivado_soak.sh"]),
    "soak_fixed": dict(file="soak_fixed_0e0b32c.bit", alt="build/soak/nexys_a7.bit", commit="0e0b32c (or any later main)",
                       build=["board/soak/vivado_soak.sh"]),
    "stft": dict(file="stft.bit", alt="build/stft/nexys_a7.bit", commit="main",
                 build=["board/sw/build.sh stft",
                        "vivado -mode batch -source scripts/vivado_board.tcl -tclargs board/sw/build/stft.hex build/stft STFT=1"]),
    # the demo-switch builds with the test harness (HARNESS_EN=1; doc/test_harness.md): one full Vivado run each
    "soak_h": dict(file="soak_harness.bit", alt="build/soak_h/nexys_a7.bit", commit="the test-harness PR",
                   build=["HARNESS=1 board/soak/vivado_soak.sh"]),
    "stft_h": dict(file="stft_harness.bit", alt="build/stft_h/nexys_a7.bit", commit="the test-harness PR",
                   build=["board/sw/build.sh stft",
                          "vivado -mode batch -source scripts/vivado_board.tcl -tclargs board/sw/build/stft.hex build/stft_h STFT=1 HARNESS_EN=1"]),
    "dash_h": dict(file="dash_harness.bit", alt="build/dash_h/nexys_a7.bit", commit="the test-harness PR",
                   build=["board/sw/build.sh menu",
                          "vivado -mode batch -source scripts/vivado_board.tcl -tclargs board/sw/build/menu.hex build/dash_h HARNESS_EN=1"]),
}


def bit_path(key):
    """The bitstream file for key: $BRV32P_DEMO_BITS/<file>, else build/<alt> in the repo; None if neither exists."""
    b = BITS[key]
    cands = []
    d = os.environ.get("BRV32P_DEMO_BITS")
    if d:
        cands.append(os.path.join(d, b["file"]))
    if b["alt"]:
        cands.append(os.path.join(ROOT, b["alt"]))
    for c in cands:
        if os.path.exists(c):
            return c
    return None


# ---- steps ----------------------------------------------------------------------------------------------------------
# load(key)                      program the bitstream (SRAM)
# cmd(argv, expect=[re], forbid=[re], rc=0|None, capture={name: re}, timeout=s)   run a host command, check its output
# pause(text)                    wait for Enter (skipped by --yes and in --dry-run)
# say(text)                      print a line of the story
# py(fn, label)                  a host-side Python step; fn(ctx) returns (ok, text)
# verify(fn, label)              fn(ctx) -> (ok, text), compares what earlier steps captured

def load(key, uart=None):
    """uart=dict(secs, expect, forbid): read the UART from just before the load, for a program that prints at configuration
    (no CPU_RESET press needed)."""
    return dict(kind="load", key=key, uart=uart)
def cmd(argv, expect=(), forbid=(), rc=0, capture=None, timeout=600, label=None):
    return dict(kind="cmd", argv=argv, expect=list(expect), forbid=list(forbid), rc=rc, capture=capture or {}, timeout=timeout, label=label)
def pause(text): return dict(kind="pause", text=text)
def say(text): return dict(kind="say", text=text)
def py(fn, label): return dict(kind="py", fn=fn, label=label)
def verify(fn, label): return dict(kind="verify", fn=fn, label=label)


def _decaps_equal(ctx):
    v, t = ctx.get("valid"), ctx.get("tampered")
    if not v or not t:
        return False, "no Decaps cycle count captured"
    ok = v == t
    return ok, f"Decaps cycles: valid {int(v):,}, tampered {int(t):,}: " + ("equal" if ok else "DIFFERENT (the claim fails)") \
        + ("  (committed measurement for seed 1 on the ext build: 1,397,493)" if ok and v == "1397493" else "")


def _clean_bug4(ctx):
    for p in ("bug4_before.jsonl", "bug4_after.jsonl"):
        try:
            os.remove(os.path.join(WORK, p))
        except OSError:
            pass
    shutil.rmtree(os.path.join(WORK, "bug4_fail"), ignore_errors=True)
    os.makedirs(WORK, exist_ok=True)
    return True, "work directory build/demo cleaned"


def _show_failure(ctx):
    import json
    d = os.path.join(WORK, "bug4_fail", "seed78")
    try:
        f = json.load(open(os.path.join(d, "failure.json")))
    except OSError:
        return False, f"no failure record in {d}"
    rec = f["record"]
    exp, act = f["expected_sig"], f["actual_sig"] or []
    names = [f"rnd_buf[{i}]" for i in range(64)] + [f"x{i}" for i in range(1, 32)] + ["mscratch"]
    lines = [f"seed {rec['seed']} ({rec['config']}), {rec.get('cycles', '?')} cycles, interrupts {rec.get('interrupts', '?')}: "
             f"Spike signature hash {rec['expected_hash']}, the board's {rec.get('actual_hash', '?')}"]
    for i, (e, a) in enumerate(zip(exp, act)):
        if e != a:
            lines.append(f"   {names[i] if i < len(names) else i}: Spike {e}  board {a}")
    lines.append(f"saved for replay in simulation: board/soak/replay.sh {d}/record.jsonl   (about 25 minutes in Icarus)")
    ok = any(l.strip().startswith("rnd_buf[20]") for l in lines)
    return ok, "\n".join(lines)


def soak_args(seed0, count, log, extra=()):
    return [PY, "board/soak/soak.py", "--port", PORT, "--seed0", str(seed0), "--count", str(count), "--log", log, *extra]


BUG_CONFIGS = "alu,branch,csr,div,mem,mixed,rvc"

DEMOS = [
    dict(
        id="D0", title="Boot and cycle counts: the board equals the simulation",
        reqs=["REQ-FPGA-4", "REQ-SW-1"], bits="bringup", default="sim", duration="2 min on the board, 1 min in simulation",
        setup="Nexys A7 on USB-UART (J6), power on. Switches all down. Read the UART at 115200 8N1. CPU_RESET reruns the program.",
        look="The three program lines on the terminal: cycle and instruction counts that were printed by the simulation first. Display: the centred banner (this build writes no code).",
        expect="BRV32P up; crc32 cycles=32902 instret=31245; fir cycles=17169 instret=14860; div cycles=4838 instret=587; DONE.",
        sim=[cmd(["board/sw/build.sh", "bringup"]),
             cmd(["board/sim.sh", "bringup"], expect=[r"crc32 cycles=32902 instret=31245", r"fir cycles=17169 instret=14860",
                                                    r"div cycles=4838 instret=587", r"DONE"], timeout=900)],
        board=[load("bringup"), pause("press CPU_RESET (the program prints once after configuration; reset prints it again)"),
               cmd([PY, "board/uart_log.py", "8", PORT], expect=[r"BRV32P up", r"crc32 cycles=32902 instret=31245",
                                                                 r"fir cycles=17169 instret=14860", r"div cycles=4838 instret=587", r"DONE"])],
        say="The same hex image ran in Icarus first; the counts are equal on silicon (doc/board_bringup.md).",
    ),
    dict(
        id="D1", title="Live counter dashboard on a monitor",
        reqs=["REQ-SEC-3", "REQ-INT-3", "REQ-UA-2"], bits="dash", default="board", duration="2 min", hsw="",
        setup="VGA to the monitor or the capture chain (1280x720 at 60 Hz). Switches down. Button C holds the current benchmark.",
        look="The coloured bar: retired cycles and the ten stall causes, redrawn from the core's own counters for each of FIR, FFT, AES, "
             "polynomial multiply (2.4 s each); IPC, mispredict share, cache stalls per 1000 instructions. No software draws it. Display code d1.",
        expect="A stable picture (the monitor locks) whose bar changes shape from benchmark to benchmark. Judged by eye; nothing to compare on the host.",
        sim=[cmd(["board/sim_dash_unit.sh"], expect=[r"hsync 40 pixels, line 1650 pixels, vsync 5 lines"], timeout=900)],
        board=[load("dash"), pause("watch the monitor: the bar should change shape every 2.4 s; the committed capture is "
                                    "_handoff/arm_prep/board_photos/d1_dashboard_capture_2026-11-30.png")],
        manual=True,
    ),
    dict(
        id="D3", title="ML-KEM-512 key exchange between the board and the laptop",
        reqs=["REQ-EXT-5", "REQ-EXT-2"], bits="kem_ext", default="board", duration="1 min (30 s run)",
        setup="UART cable to the laptop. Switches down. Load from cold and use --seed 1 so the cycle counts repeat.",
        look="'equals the model's KeyGen', 'shared secrets MATCH' in both directions, and the three core-cycle counts. Display: the centred banner (this build writes no code).",
        expect="Both directions MATCH; ext build; KeyGen 1,289,817 and Decaps 1,397,493 for --seed 1 from a cold load.",
        sim=[cmd(["fpga/kem/build.sh", "ext"]),
             cmd([PY, "fpga/kem/host.py", "--sim", "--backend", "ext", "--direction", "board-keygen", "--seed", "1"],
                 expect=[r"equals the model's KeyGen\(d, z\): True", r"shared secrets MATCH"], timeout=3600)],
        board=[load("kem_ext"),
               cmd([PY, "fpga/kem/host.py", "--port", PORT, "--direction", "both", "--seed", "1"],
                   expect=[r"ext build", r"equals the model's KeyGen\(d, z\): True", r"shared secrets MATCH",
                           r"KeyGen 1289817, Encaps 1311253, Decaps 1397493"], forbid=[r"DIFFER"])],
    ),
    dict(
        id="D7", title="Constant time on silicon: valid and tampered ciphertext take the same cycles",
        reqs=["REQ-SEC-4", "REQ-EXT-5"], bits="kem_ext", default="board", duration="2 min (two cold loads, two 15 s runs)",
        setup="As D3. Cold load before each run: the counts differ by hundreds between a cold and a warm core.",
        look="The two 'board timing' lines: Decaps is the same number; the tampered run's secret differs (implicit rejection) "
             "yet equals the model's J(z||ct').",
        expect="Decaps cycles equal (seed 1: 1,397,493 both); valid run MATCH; tampered run implicit rejection PASS.",
        sim=[cmd(["tests/bench/run_ct.sh", "ext"], timeout=3600)],
        board=[load("kem_ext"),
               cmd([PY, "fpga/kem/host.py", "--port", PORT, "--direction", "board-keygen", "--seed", "1"],
                   expect=[r"shared secrets MATCH"], capture={"valid": r"Decaps (\d+)\s*$"}),
               say("Cold load again, then the same run with one ciphertext byte flipped."),
               load("kem_ext"),
               cmd([PY, "fpga/kem/host.py", "--port", PORT, "--direction", "board-keygen", "--seed", "1", "--tamper"],
                   expect=[r"implicit rejection: hashes differ, and the board's equals J\(z \|\| ct'\) from the model: PASS"],
                   capture={"tampered": r"Decaps (\d+)\s*$"}),
               verify(_decaps_equal, "Decaps cycles equal")],
    ),
    dict(
        id="D6", title="Secure boot: the good image boots, one flipped bit is refused",
        reqs=["REQ-SEC-1", "REQ-EXT-2"], bits="secboot_good", default="board", duration="3 min (two loads)",
        setup="SW15 up for the ` 8AU32P ` banner (SW15 down shows 600d / dead). Green LD16/LD17 = booted, red = refused. "
              "The UART is read from just before each load (the ROM prints at configuration); CPU_RESET reruns the ROM.",
        look="LEDs and display (no code: the centred banner in banner mode), and the UART: hash, the cycle count (0xc32b in both), BOOT or REFUSED.",
        expect="Good: 'secboot: hash 411899a0 cycles 0000c32b BOOT', 'secboot app: running', DONE. Tampered: 'hash 94849c7a ... REFUSED'.",
        sim=[cmd(["board/sim_secboot.sh", "good"], timeout=900), cmd(["board/sim_secboot.sh", "tampered"], timeout=900)],
        board=[load("secboot_good", uart=dict(secs=30, expect=[r"secboot: hash 411899a0 cycles 0000c32b BOOT", r"secboot app: running", r"DONE"])),
               say("Now the same ROM and application with one bit of the image flipped (a second bitstream; the digest fuse is the same)."),
               load("secboot_tampered", uart=dict(secs=30, expect=[r"secboot: hash 94849c7a cycles 0000c32b REFUSED"], forbid=[r"app: running"]))],
    ),
    dict(
        id="BUG", title="Seeded bug: a check that can fail (found only on the board, fixed, replayed)",
        reqs=["REQ-VER-3", "REQ-VER-1", "REQ-ISA-1", "REQ-VER-4"], bits="soak_bug4", default="board", duration="3 min (two loads, two 20 s runs)",
        setup="SW14 UP (the soak loader; the ROM prints a warning if it reads down). UART cable to the laptop. Spike installed on the host.",
        look="Seeds 76, 77 match; seed 78 MISMATCH: one word of the 96-word signature, rnd_buf[20], differs from Spike's. "
             "After loading the fixed bitstream the same three seeds all match.",
        expect="Bug-4 core: match, match, MISMATCH (seed 78, rnd_buf[20] 5237015f vs 5237ff5f). Fixed core: 3 match.",
        story=["The check is a random program, run on the board and in Spike, and the 96-word signatures compared. "
               "It caught a bug the simulation and directed tests had not reached: a divide lost to a stale taken prediction "
               "left in the branch predictor by an earlier program (seed 78 passes alone, fails after 76, 77).",
               "The fix is commit 0e0b32c (rtl/core/brv32p_core.v, branch_mispredict_ex not taken while the divider is busy); "
               "the directed test is tests/directed/btb_alias_div.S; the soak configurations include 'div' to aim at it. "
               "49 of the 49 programs that failed before pass now; 386,425 programs overnight, none left unexplained (doc/board_soak.md)."],
        sim=None,
        board=[py(_clean_bug4, "clean the demo work directory"),
               load("soak_bug4"), pause("SW14 up? then press Enter"),
               cmd(soak_args(76, 3, "build/demo/bug4_before.jsonl", ["--configs", BUG_CONFIGS, "--fail-dir", "build/demo/bug4_fail"]),
                   expect=[r"seed 78 \(\w+\): MISMATCH", r"first differences: rnd_buf\[20\] exp (5237015f|5237ff5f) got (5237015f|5237ff5f)",
                           r"programs 3\s+match 2\s+mismatch 1"], rc=1),
               py(_show_failure, "the diff and the replay command"),
               say("Directed test that now reproduces it in simulation: tests/directed/btb_alias_div.S; fix: commit 0e0b32c."),
               load("soak_fixed"), pause("SW14 up? then press Enter"),
               cmd(soak_args(76, 3, "build/demo/bug4_after.jsonl", ["--configs", BUG_CONFIGS, "--fail-dir", "build/demo/bug4_fail_fixed"]),
                   expect=[r"programs 3\s+match 3\s+mismatch 0"], forbid=[r"MISMATCH"])],
    ),
    dict(
        id="SOAK", title="Soak live: random programs on the board against Spike, with a live view",
        reqs=["REQ-VER-3", "REQ-ISA-1", "REQ-ISA-2", "REQ-ISA-6", "REQ-INT-1", "REQ-INT-3"], bits="soak_fixed", default="board",
        hsw="SW14=1", hsoft=True,
        duration="2 min for 60 programs; leave it running for the interview",
        setup="SW14 UP. UART cable. Spike on the host. The view needs a terminal of at least 100x30.",
        look="Programs, match/mismatch/hang counts, programs per hour, the configuration mix, coverage events per 1000 instructions, "
             "the last failure (none expected on the fixed core). Display code So while the loader waits.",
        expect="60 programs, 0 mismatch, 0 hang.",
        sim=[cmd([PY, "board/soak/soak_view.py", "--run", "--plain", "--", "--sim", "--count", "2", "--log", "build/demo/soak_sim.jsonl",
                  "--fail-dir", "build/demo/soak_sim_fail"], expect=[r"SOAK SUMMARY programs 2 match 2 mismatch 0 hang 0"], timeout=3600)],
        board=[load("soak_fixed"), pause("SW14 up? then press Enter (Ctrl-C ends the view early; the summary line is printed on exit)"),
               cmd([PY, "board/soak/soak_view.py", "--run", "--", "--port", PORT, "--seed0", "1000", "--count", "60",
                    "--log", "build/demo/soak_live.jsonl", "--fail-dir", "build/demo/soak_live_fail"],
                   expect=[r"SOAK SUMMARY programs 60 match 60 mismatch 0 hang 0"], timeout=1800)],
    ),
    dict(
        id="STFT", title="Live spectrogram of the microphone on VGA and USB",
        reqs=["REQ-EXT-1", "REQ-SEC-2"], bits="stft", default="board", duration="3 min", hsw="SW0=1,SW1=1,SW5:3=4",
        setup="VGA to the monitor or capture chain. SW14 and SW15 down; SW0 plain/Xbrvdsp, SW1 tone, SW2 chirp, SW9 CQT, SW13 colour bars "
              "(video-path check). Use SW1 up (tone) in a quiet room so the waterfall is not black. USB: the FT2232's second channel.",
        look="The waterfall and the readouts (cycles per frame, CPU load, dropped frames). SW0 up: the Xbrvdsp build, fewer cycles per frame. Display code St.",
        expect="The viewer opens and draws frames (the frame checker reports a clean stream). Judged by eye; the plain build drops frames by design.",
        sim=[cmd(["fpga/audio/fw/run_stft.sh"], timeout=3600)],
        board=[load("stft"), pause("SW1 up for the tone (SW5:3 picks the frequency); then press Enter to open the viewer (close its window to finish)"),
               cmd([PY, "board/stft_viewer.py", "--port", STFT_PORT], timeout=3600, rc=None)],
        manual=True,
    ),
]
DEMO_BY_ID = {d["id"]: d for d in DEMOS}


# ---- running ---------------------------------------------------------------------------------------------------------

def vivado():
    return os.environ.get("VIVADO") or shutil.which("vivado") or "/opt/Xilinx/2025.2/Vivado/bin/vivado"


def load_argv(path):
    return [vivado(), "-mode", "batch", "-source", "board/program_sram.tcl", "-tclargs", path]


def fmt(argv):
    return " ".join(a if re.fullmatch(r"[\w./:=,@+-]+", a) else repr(a) for a in argv)


def run_stream(argv, timeout):
    """Run argv from the repo root, echoing the output as it arrives. Returns (rc, output)."""
    p = subprocess.Popen(argv, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", bufsize=1)
    out, t0 = [], time.time()
    try:
        for line in p.stdout:
            sys.stdout.write("    | " + line if line.endswith("\n") else "    | " + line + "\n")
            sys.stdout.flush()
            out.append(line)
            if time.time() - t0 > timeout:
                p.kill()
                out.append(f"TIMEOUT after {timeout} s\n")
                break
        p.wait()
    except KeyboardInterrupt:
        p.terminate()
        p.wait()
        out.append("INTERRUPTED\n")
    return p.returncode, "".join(out)


def harness_apply(text, soft_reset=False):
    """Set the switches through the harness; True when applied. A bitstream with no harness, or SW15 up (LOCAL), leaves the prompts in place."""
    sys.path.insert(0, os.path.join(ROOT, "board", "harness"))
    sys.path.insert(0, os.path.join(ROOT, "board", "soak"))
    import harness
    port = harness.open_port("board", PORT)
    try:
        h = harness.Harness(port)
        if not h.present():
            print("  no harness answers (ID read failed): this bitstream has none; set the switches by hand as the prompts say")
            return False
        if text:
            h.set_from_text(text)
        if h.is_local():
            print("  SW15 is UP: local control. The harness holds the override but the physical switches are in force; "
                  "put SW15 down for remote control (LD15 lit), or set the switches by hand")
            return False
        if soft_reset:
            h.soft_reset()
        print(f"  harness: switches set ({text or 'none'}); SW_EFF = 0x{h.read('SW_EFF'):05x}; LD15 shows REMOTE")
        return True
    except harness.HarnessError as e:
        print(f"  harness: {e}")
        return False
    finally:
        port.close()


def run_steps(steps, dry, yes, entry=None):
    """Returns (verdict, notes): verdict PASS, FAIL or SKIP."""
    ctx, notes, manual_seen = {}, [], False
    for s in steps:
        k = s["kind"]
        if k == "say":
            print(f"  -- {s['text']}")
        elif k == "pause" and ctx.get("by_harness") and re.search(r"SW\d|switch", s["text"], re.I):
            print(f"  >> (set by the harness, no hand needed) {s['text']}")
        elif k == "pause":
            print(f"  >> {s['text']}")
            if not dry and not yes:
                try:
                    input("     [Enter to continue] ")
                except EOFError:
                    pass
        elif k == "load":
            key = H_BITS.get(s["key"], s["key"]) if OPTS["harness"] else s["key"]
            if key != s["key"] and bit_path(key) is None:
                print(f"  note: harness bitstream {BITS[key]['file']} not found; using {BITS[s['key']]['file']} (no harness)")
                key = s["key"]
            s = dict(s, key=key)
            p = bit_path(s["key"])
            b = BITS[s["key"]]
            if p is None:
                if dry:
                    print(f"  $ {fmt(load_argv('<' + b['file'] + '>'))}    (bitstream not found yet)")
                    continue
                print(f"  SKIP: bitstream '{b['file']}' not found in $BRV32P_DEMO_BITS or {b['alt']}. Build it ({b['commit']}):")
                for c in b["build"]:
                    print(f"        {c}")
                return "SKIP", ["missing bitstream " + b["file"]]
            argv = load_argv(os.path.relpath(p, ROOT) if p.startswith(ROOT) else p)
            print(f"  $ {fmt(argv)}")
            if dry:
                continue
            u = s.get("uart")
            if u:   # start reading before the load: the program prints as soon as the FPGA is configured
                uargv = [PY, "board/uart_log.py", str(u["secs"]), PORT]
                print(f"  $ {fmt(uargv)}    (started before the load)")
                up = subprocess.Popen(uargv, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
                time.sleep(2)
            rc, out = run_stream(argv, 300)
            if rc != 0 or "DONE=1" not in out:
                if u:
                    up.kill()
                return "FAIL", [f"load of {b['file']} failed (rc {rc}); see 'Known failure modes' in doc/demo_runbook.md"]
            if u:
                uout, _ = up.communicate(timeout=u["secs"] + 30)
                uout = uout.replace("\r", "")
                for l in uout.splitlines():
                    if l.strip():
                        print("    | " + l)
                for rx in u.get("expect", []):
                    if not re.search(rx, uout, re.M):
                        return "FAIL", [f"expected UART output not seen: /{rx}/"]
                for rx in u.get("forbid", []):
                    if re.search(rx, uout, re.M):
                        return "FAIL", [f"unexpected UART output seen: /{rx}/"]
                notes.append(f"UART after loading {b['file']}: matched {len(u.get('expect', []))} expected pattern(s)")
            sw = OPTS["switches"] or (entry or {}).get("hsw")
            if sw is not None and s["key"].endswith("_h") or OPTS["switches"]:
                time.sleep(2)
                if harness_apply(sw, soft_reset=bool((entry or {}).get("hsoft"))):
                    ctx["by_harness"] = True
                    notes.append(f"switches set through the harness ({sw})")
        elif k == "cmd":
            print(f"  $ {fmt(s['argv'])}")
            if dry:
                continue
            rc, out = run_stream(s["argv"], s["timeout"])
            for name, rx in s["capture"].items():
                m = re.findall(rx, out, re.M)
                if m:
                    ctx[name] = m[-1]
            if s["rc"] is not None and rc != s["rc"]:
                return "FAIL", [f"exit code {rc}, expected {s['rc']}"]
            for rx in s["expect"]:
                if not re.search(rx, out, re.M):
                    return "FAIL", [f"expected output not seen: /{rx}/"]
            for rx in s["forbid"]:
                if re.search(rx, out, re.M):
                    return "FAIL", [f"unexpected output seen: /{rx}/"]
            notes.append("matched " + str(len(s["expect"])) + " expected pattern(s)" if s["expect"] else "ran")
        elif k in ("py", "verify"):
            print(f"  = {s['label']}")
            if dry:
                continue
            ok, text = s["fn"](ctx)
            for l in text.splitlines():
                print("    " + l)
            if not ok:
                return "FAIL", [text.splitlines()[0]]
            notes.append(text.splitlines()[0])
    return "PASS", notes


def show(d):
    print(f"{d['id']}: {d['title']}")
    print(f"  requirements : {', '.join(d['reqs'])}")
    print(f"  bitstream    : {BITS[d['bits']]['file']} ({BITS[d['bits']]['commit']}); " + ("found" if bit_path(d["bits"]) else "NOT FOUND"))
    print(f"  duration     : {d['duration']}")
    print(f"  setup        : {d['setup']}")
    print(f"  look at      : {d['look']}")
    print(f"  expected     : {d['expect']}")
    if d.get("manual"):
        print("  note         : the board part is judged by eye; PASS means the commands ran and the expected text/exit codes appeared")
    for t in d.get("story", []):
        print(f"  story        : {t}")
    for label, steps in (("board", d.get("board")), ("simulation", d.get("sim"))):
        if steps:
            print(f"  commands ({label}):")
            run_steps(steps, True, True)
    print(f"  rebuild      : " + "; ".join(BITS[d["bits"]]["build"]))


def run_demo(d, sim, dry, yes):
    mode = "sim" if sim else d["default"]
    steps = d.get(mode) or None
    if steps is None:
        alt = "sim" if mode == "board" else "board"
        if sim or not d.get(alt):
            print(f"== {d['id']}: {d['title']} ==\n  SKIP: no {mode} route for this entry")
            return "SKIP"
        mode, steps = alt, d[alt]
    print(f"== {d['id']}: {d['title']}  [{mode}]  requirements {', '.join(d['reqs'])}  (about {d['duration']}) ==")
    if mode == "board":
        print(f"  setup: {d['setup']}")
        print(f"  look : {d['look']}")
        for t in d.get("story", []):
            print(f"  story: {t}")
    print(f"  expected: {d['expect']}")
    verdict, notes = run_steps(steps, dry, yes, d)
    if dry:
        verdict = "DRY-RUN"
    print(f"  {verdict}: {d['id']} " + ("; ".join(notes[-2:]) if notes else ""))
    if verdict == "PASS" and d.get("manual") and mode == "board":
        print("  (commands passed; the picture itself is judged by eye)")
    return verdict


# ---- self-check --------------------------------------------------------------------------------------------------------

def spec_ids():
    return set(re.findall(r"\| (REQ-[A-Z]+-\d+) \|", open(SPEC).read()))


def referenced_files(d):
    out = set()
    for key in ("sim", "board"):
        for s in d.get(key) or []:
            if s["kind"] == "cmd":
                for a in s["argv"]:
                    if isinstance(a, str) and re.match(r"(board|fpga|tests|scripts|doc)/[\w./-]+$", a):
                        out.add(a)
    return out


def check():
    errs, ids = [], spec_ids()
    for d in DEMOS:
        for r in d["reqs"]:
            if r not in ids:
                errs.append(f"{d['id']}: requirement {r} is not in doc/specification.md")
        for f in sorted(referenced_files(d)):
            if not os.path.exists(os.path.join(ROOT, f)):
                errs.append(f"{d['id']}: file {f} does not exist")
        if d["bits"] not in BITS:
            errs.append(f"{d['id']}: unknown bitstream {d['bits']}")
        for key in ("sim", "board"):
            for s in d.get(key) or []:
                if s["kind"] == "load" and s["key"] not in BITS:
                    errs.append(f"{d['id']}: unknown bitstream {s['key']}")
        for k in ("title", "reqs", "setup", "look", "expect", "duration", "default"):
            if not d.get(k):
                errs.append(f"{d['id']}: empty {k}")
    for k, b in BITS.items():
        for c in b["build"]:
            first = c.split()[0]
            if first.startswith(("board/", "fpga/")) and not os.path.exists(os.path.join(ROOT, first)):
                errs.append(f"bitstream {k}: build script {first} does not exist")
    if not os.path.exists(os.path.join(ROOT, "board", "program_sram.tcl")):
        errs.append("board/program_sram.tcl is missing")
    for f in ("board/soak/soak_view.py", "doc/demo_runbook.md", "tests/directed/btb_alias_div.S"):
        if not os.path.exists(os.path.join(ROOT, f)):
            errs.append(f"{f} is missing")
    return errs


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--list", action="store_true", help="the menu")
    ap.add_argument("--show", metavar="ID", help="everything about one entry, with its commands")
    ap.add_argument("--only", metavar="ID", action="append", help="run this entry (repeatable); default: ask")
    ap.add_argument("--all", action="store_true", help="run every entry in order")
    ap.add_argument("--dry-run", action="store_true", help="print the commands, run nothing")
    ap.add_argument("--sim", action="store_true", help="the simulation route (no board, no bitstream)")
    ap.add_argument("--yes", action="store_true", help="do not wait at the 'press / set a switch' prompts")
    ap.add_argument("--check", action="store_true", help="self-check: files, scripts and requirement ids exist")
    ap.add_argument("--harness", action="store_true", help="load the HARNESS_EN=1 bitstream of an entry that has one (SOAK, STFT, D1) and set its "
                    "switches through the harness (no hand on a switch)")
    ap.add_argument("--switches", metavar="SPEC", help="switches to set through the harness after each load: 'SW1=1,SW5:3=4,BTNC=1' or a hex word; "
                    "SW15 stays physical (up = LOCAL: the override is off and this says so)")
    ap.add_argument("--harness-check", nargs="?", const="", metavar="TESTS", help="run the harness acceptance tests on the board that is loaded now; "
                    "TESTS (override,soak,stft; default all) picks the ones that fit the bitstream: soak build override,soak; STFT build override,stft; dashboard override")
    a = ap.parse_args()
    OPTS["harness"], OPTS["switches"] = a.harness, a.switches
    if a.harness_check is not None:
        return subprocess.call([PY, "tests/harness/test_shared.py", "--target", "board", "--port", PORT] + (["--only", a.harness_check] if a.harness_check else []), cwd=ROOT)
    if a.check:
        errs = check()
        for e in errs:
            print("ERROR:", e)
        print(f"check: {len(DEMOS)} entries, {len(BITS)} bitstreams, {len(errs)} error(s)")
        return 1 if errs else 0
    if a.list or (not a.only and not a.all and not a.show):
        print(f"{'id':<5}{'title':<84}{'requirements':<58}{'bitstream':<30}time")
        for d in DEMOS:
            print(f"{d['id']:<5}{d['title']:<84}{', '.join(d['reqs']):<58}{BITS[d['bits']]['file']:<30}{d['duration']}")
        print("\nboard/demo/demo.py --show ID | --only ID [--dry-run] | --all | --check     (doc/demo_runbook.md)")
        return 0
    if a.show:
        if a.show not in DEMO_BY_ID:
            print("unknown id", a.show)
            return 2
        show(DEMO_BY_ID[a.show])
        return 0
    ids = [d["id"] for d in DEMOS] if a.all else a.only
    bad = [i for i in ids if i not in DEMO_BY_ID]
    if bad:
        print("unknown id:", ", ".join(bad), "(--list shows them)")
        return 2
    results = {}
    for i in ids:
        results[i] = run_demo(DEMO_BY_ID[i], a.sim, a.dry_run, a.yes)
    if len(ids) > 1:
        print("\n" + "  ".join(f"{i}:{v}" for i, v in results.items()))
    return 1 if "FAIL" in results.values() else 0


if __name__ == "__main__":
    sys.exit(main())
