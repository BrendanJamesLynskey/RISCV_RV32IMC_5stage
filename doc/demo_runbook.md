# Demo runbook: ten minutes with the board

A walkthrough of BRV32P on the real Nexys A7-100T that shows the specification, its checks and the evidence on one board.
Everything runs from one menu (`board/demo/demo.py`); each step below names the entry, the requirement ids it demonstrates
(from [specification.md](specification.md)), what to say in a line, what to run, what to point at, and what to fall back to
if the board misbehaves. The board loads over JTAG into the configuration SRAM only (`board/program_sram.tcl`): nothing is
written to flash, a power cycle returns the board to blank.

```
board/demo/demo.py --list                      the menu
board/demo/demo.py --show D7                   one entry: setup, commands, what to look at, expected result
board/demo/demo.py --only D7 --dry-run         print the commands only
board/demo/demo.py --only D7                   load the bitstream, run the host command, print PASS or FAIL
board/demo/demo.py --only D0 --sim             the simulation route (no board, no bitstream)
board/demo/demo.py --check                     self-check (also `python3 -m pytest tests/demo -q`)
```

Bitstreams come from `$BRV32P_DEMO_BITS` (a directory) or, failing that, `build/` in the repo. An entry whose bitstream is
missing reports SKIP and prints the commands that build it. `$BRV32P_PORT` is the board's UART (default: the by-id path of
the owner's cable), `$BRV32P_STFT_PORT` the STFT stream (default `/dev/ttyUSB1`), `$VIVADO` the vivado binary.

## The walkthrough (about ten minutes)

| # | Entry | Say (one line) | Run | Point at | Proves | Time |
|---|---|---|---|---|---|---|
| 1 | D0 | "The board runs the same program as the simulation and the cycle counts are equal." | `demo.py --only D0` | Three result lines: crc32 32,902 / fir 17,169 / div 4,838 cycles, as printed by Icarus first | REQ-FPGA-4, REQ-SW-1 | 1 min |
| 2 | D1 | "The core's own counters draw this picture; no software is in the loop." | `demo.py --only D1` | The stacked bar changing shape per benchmark (FIR, FFT, AES, polynomial multiply), IPC and stall numbers | REQ-SEC-3, REQ-INT-3, REQ-UA-2 | 1 min |
| 3 | D3 | "A laptop and the board agree on an ML-KEM key; the Xbrvdsp build takes about 1.4 M cycles per Decaps." | `demo.py --only D3` | `equals the model's KeyGen: True`, `shared secrets MATCH` in both directions, the cycle line | REQ-EXT-5, REQ-EXT-2 | 1 min |
| 4 | D7 | "The requirement says a tampered ciphertext must not change the time; here it is on silicon." | `demo.py --only D7` | The two Decaps counts, equal (seed 1: 1,397,493); the tampered run still agrees with the model's rejection secret | REQ-SEC-4 | 2 min |
| 5 | D6 | "Secure boot: one flipped bit and the CPU never fetches the application." | `demo.py --only D6` | Green LEDs and `BOOT` against red LEDs and `REFUSED`; same cycle count 0xc32b | REQ-SEC-1 | 2 min |
| 6 | BUG | "The check caught a core bug that simulation had not, on the board, with a random program." | `board/soak/demo_bug4.sh` | Seed 78 MISMATCH at `rnd_buf[20]` (5237015f against 5237ff5f), then 3 matches on the fixed core | REQ-VER-3, REQ-VER-1, REQ-ISA-1, REQ-VER-4 | 2 min |
| 7 | SOAK | "And it ran 386,425 of them overnight." | `demo.py --only SOAK` (or leave `soak_view.py` open all along) | Programs, mismatch 0, programs per hour, events per 1000 instructions | REQ-VER-3, REQ-ISA-6, REQ-INT-1 | 1 min |
| 8 | STFT | "Real-time spectrogram of the microphone, on VGA and USB." (optional, if there is time) | `demo.py --only STFT` | The waterfall, cycles per frame plain against Xbrvdsp (SW0) | REQ-EXT-1, REQ-SEC-2 | 1 min |

Order logic: 1 and 2 show the board is the real core; 3 and 4 show a specified, measured security property; 5 shows a
check that refuses a bad input with proofs behind it; 6 and 7 are the verification story: a requirement, a check able to
fail, the failure found on silicon, the fix, the directed test and the replay.

### The story for step 6 (the seeded-bug demo)

1. The soak loader on the board runs random programs and compares a 96-word signature with Spike's.
2. With the **bug-4 core** (bitstream built at commit `1ddd85a`, before the fix): seeds 76 and 77 match, **seed 78 mismatches**
   in one word: a divide had not written its destination. It passes alone and fails after 76 and 77: the branch predictor held a
   "taken" entry from an earlier program at the divide's address, and the flush that corrects a wrong prediction also abandoned
   the divide (found by the board soak; [board_soak.md](board_soak.md)).
3. The program, the two signatures and the log line are saved; the replay command (`board/soak/replay.sh <dir>/record.jsonl`,
   about 25 minutes in Icarus) reproduces it in simulation.
4. The directed test that now catches it in a few seconds is `tests/directed/btb_alias_div.S`; the fix is commit `0e0b32c`
   (the mispredict of a non-branch is not taken while the divider is busy).
5. With the **fixed core** (bitstream at `0e0b32c`) the same three seeds all match; the 49 programs that failed before pass.

## Setup checklist

- Board: Nexys A7-100T, power on (J13 / USB). Away from the desk: 5 V into J13 with JP3 = WALL, never 9 or 12 V.
- JTAG/UART: the micro-USB to the laptop (J6). Only the cable with serial `210292AE3B73A` is ever opened by the loader; if it
  is absent the script stops and tells you. Check: `ls /dev/serial/by-id/` shows `...210292AE3B73-if01-port0`.
- Host: Vivado 2025.2 (`/opt/Xilinx/2025.2/Vivado/bin/vivado`), Python 3 with pyserial (STFT viewer also numpy, matplotlib),
  Spike (`~/.local/opt/spike/bin/spike`) for the soak entries, `riscv64-unknown-elf-gcc` for the simulation routes.
- Bitstreams in one directory: `export BRV32P_DEMO_BITS=<dir>` and confirm with `board/demo/demo.py --list` and `--show <id>`
  (it says FOUND or NOT FOUND). The bitstream files, and how to rebuild each, are in the table below.
- Switches (SW0 is rightmost): all down to start. **SW14 up** for the soak loader (BUG, SOAK); SW15 up for the ` 8AU32P `
  banner on the 7-segment display (D6; SW15 down shows `600d` or `dead`); the dashboard menu, soak loader and STFT firmware also put a two-character code on the display (`d1`, `So`, `St`; banner mode shows `8AU32P` plus the code, hex mode shows the code on the left two digits; `doc/board_bringup.md`), while bring-up, ML-KEM and secure-boot builds write none and show the centred banner (their measured counts and image hash are quoted, so their firmware is unchanged); STFT: SW0 Xbrvdsp, SW1 tone, SW2 chirp, SW9 CQT, SW13
  colour bars, SW5:3 tone frequency. Button C holds the current dashboard benchmark. CPU_RESET reruns whatever is loaded.
- Capture chain (for a recording or a screen share): Nexys VGA -> VGA-to-HDMI converter -> capture dongle (720p only) -> laptop.
  The converter takes its power from a USB host port. A direct VGA monitor needs none of it. The Nexys A7 has no HDMI output.
- Dry run first: `board/demo/demo.py --all --dry-run --yes` prints every command; `board/demo/demo.py --check` confirms
  the files and requirement ids.

### Bitstreams and how to rebuild each

Every one is a full Vivado run (11 to 15 minutes). A new program for an existing build (same generics) can instead be swapped
into its routed checkpoint with `board/swap_program.tcl` in about a minute; `updatemem` bitstreams do not run. Build in a worktree at the commit named, one build at a time, under
`systemd-run --user --scope -p MemoryMax=8G`. The finished files used for the interview are kept in
`_handoff/arm_prep/demo_bitstreams/` on the build machine; point `BRV32P_DEMO_BITS` at that directory.

| Key | File | Commit | Build |
|---|---|---|---|
| `soak_bug4` | `soak_bug4_prefix_1ddd85a.bit` | `1ddd85a` (core before the fix) | `board/soak/vivado_soak.sh` |
| `soak_fixed` | `soak_fixed_0e0b32c.bit` | `0e0b32c` or any later main | `board/soak/vivado_soak.sh` |
| `kem_ext` | `kem_board_ext_d9138f3.bit` | `d9138f3` (ML-KEM Xbrvdsp image) | `fpga/kem/build.sh ext`, then `vivado -mode batch -source scripts/vivado_board.tcl -tclargs fpga/kem/build/kem_ext.hex build/kem_ext` |
| `secboot_good`, `secboot_tampered` | `secboot_good.bit`, `secboot_tampered.bit` | main | `fpga/secboot/vivado_secboot.sh good` / `tampered` -> `build/secboot_<variant>/nexys_a7.bit` |
| `dash` | `dash.bit` | main | `board/sw/build.sh menu`, then `vivado_board.tcl -tclargs board/sw/build/menu.hex build/dash` |
| `bringup` | `bringup.bit` | main | `board/sw/build.sh bringup`, then `vivado_board.tcl ... build/bringup` |
| `stft` | `stft.bit` | main | `board/sw/build.sh stft`, then `vivado_board.tcl -tclargs board/sw/build/stft.hex build/stft STFT=1` |

Details of each design: [board_bringup.md](board_bringup.md), [board_soak.md](board_soak.md), [kem_demo.md](kem_demo.md),
[secure_boot.md](secure_boot.md), [stft_demo.md](stft_demo.md), [constant_time.md](constant_time.md).

## The live soak view

`board/soak/soak_view.py <log.jsonl>` follows a soak log (curses on a terminal, scrolling text with `--plain`, one snapshot with
`--once`); `board/soak/soak_view.py --run -- --port <uart> --count 0 --log soak.jsonl` runs `soak.py` as a child and shows it.
It shows programs, match / mismatch / hang / error, programs per hour (whole log and last 100), instructions, cycles and
interrupts, the per-configuration counts, the counter events per 1000 instructions, and the last failure; `q` quits and a
summary line is printed. Try it on any finished log: `board/soak/soak_view.py soak.jsonl --once`.

## Switches by harness, and SW15 local or remote

With a harness bitstream (`HARNESS_EN=1`: `soak_harness.bit`, `stft_harness.bit`, `dash_harness.bit`; builds in
[test_harness.md](test_harness.md)) `demo.py --harness` sets the switches over the UART instead of asking for a hand:
`demo.py --only STFT --harness` sets SW0, SW1 and SW5:3, `--only SOAK --harness` sets SW14 and soft-resets the SoC, and
`--switches "SW1=1,SW2=1"` (or a hex word) sets any set after the load. `demo.py --harness-check` runs the three shared tests
on the board that is loaded.

**SW15 is the selector.** SW15 up = LOCAL: the harness' override is off, the physical switches count, the display shows the banner,
and `demo.py` says "SW15 is UP: local control" and keeps its prompts. SW15 down = REMOTE: the override applies and LD15 is lit. To
use the other switches by hand during a demo, put SW15 up. A bitstream without a harness answers no ID read; `demo.py` then keeps
the physical-switch prompts.

## Known failure modes and recovery

| Symptom | Cause | Recovery |
|---|---|---|
| Loader says `cable 210292AE3B73A not found` | The board's cable is not the first target, or unplugged; the script never falls back to another cable | Replug; `ls /dev/serial/by-id/`; make sure no other Vivado session holds the hardware server |
| Bitstream loads, UART silent | A bitstream made by `updatemem` | Use a full Vivado build or `board/swap_program.tcl` |
| UART garbage or no reply after a soak or STFT run | The soak switches the UART to 921,600 baud, the STFT stream is 1 Mbaud | Load the bitstream again (it resets the baud rate to 115,200), or press CPU_RESET; the soak resets with a serial BREAK |
| D7 counts differ between runs by tens or hundreds of cycles | Warm core (caches, predictor) from an earlier run | Cold load (the entry loads before each run) and `--seed 1`; compare valid and tampered from equal starts |
| D3 shows `NAK(bad CRC)` once | Deliberate retry path of the framed protocol | Nothing; it resends |
| Soak mismatch on a `amo` seed in a long run | A Spike timing artefact, one of 12 explained in [board_soak.md](board_soak.md) | Replay it (`board/soak/replay.sh`), see the explanation; a mismatch on any other configuration is a finding |
| Monitor shows no picture, or a pure black frame loses lock | A frame of exactly black gives the converter nothing to lock to; the plot floor is 0x111 (one step in each channel) for that reason | Make sound or raise SW1 (tone) so the waterfall is not empty; SW13 shows eight colour bars to test the video path alone |
| STFT shows `DROPPED` and CPU 102% on the plain build | By design: the plain FFT does not fit one frame time | Raise SW0 for the Xbrvdsp build |
| Dashboard PROGRAM line blank | Seen in the committed capture; the cause (the name window at 0x2000_0400 not yet written, or a capture before the first write) is not established | Wait for the next benchmark (2.4 s); say so if it stays blank |
| The BUG demo shows 3 matches on the first run | The wrong bitstream (the fixed one) was loaded | Check `board/demo/demo.py --show BUG`: the first file must be `soak_bug4_prefix_1ddd85a.bit` |
| Everything fails at once | Board power (supply J13 off, JP3 not WALL) | Check the power switch and the supply; reload |

## Fallback if the board will not cooperate

Everything shown above is committed or reproducible without the board:

- `board/demo/demo.py --only D0 --sim`, `--only D1 --sim`, `--only D6 --sim`, `--only D7 --sim`, `--only SOAK --sim` run the same
  checks in Icarus (the board top level, real UART RTL, the loader ROM).
- Board evidence: [board_bringup.md](board_bringup.md) (counts equal the simulation), [kem_demo.md](kem_demo.md) (cycle counts
  and the model comparison), [secure_boot.md](secure_boot.md) (good and tampered logs, photographs), [board_soak.md](board_soak.md)
  (the soak figures and the bug), [stft_demo.md](stft_demo.md) (the capture), [constant_time.md](constant_time.md) (the cycle study).
- The requirement ids and the evidence behind each are in [specification.md](specification.md), including what is not met
  (REQ-FPGA-2: 100 MHz) and what is still pending.
