# Secure boot on BRV32P: measure, compare, then jump

A small boot ROM measures the application image with the core's own SHA-256 instructions, hands the digest to a
write-once "fuse" register block that compares it in hardware, and runs the image only if the digest matches the
reference. This document covers what was built, what was measured and proved, and, as plainly as possible, what
it does **not** protect against. The simulation and formal side is in the first sections; the board build (stage D6,
"On the Nexys A7 board" below) wires the status to the RGB LEDs and builds a good and a tampered bitstream.
**Run on the board (Nexys A7-100T, 30 Nov 2026), from SRAM loaded over JTAG (no flash):** the tampered image printed `secboot: hash 94849c7a cycles 0000c32b REFUSED` and nothing more; the genuine image printed `secboot: hash 411899a0 cycles 0000c32b BOOT`, `secboot app: running` and `DONE`. Both match the board-top simulation exactly, including the ROM's cycle count.
Logs and photographs: [board_evidence/2026-11-30/](board_evidence/2026-11-30/README.md). The tampered bitstream has one bit of the application flipped (bit 3 of byte 500); the two runs are two bitstreams, not a switch at run time.

| Where | What |
|---|---|
| `rtl/periph/secboot_fuse.v` | the fuse block: reference digest, candidate digest, lock, status (SoC address `0x2000_0300`) |
| `rtl/periph/secboot_gate.v` | the instruction-fetch gate: nothing outside the ROM is fetched until the status is BOOTED |
| `rtl/brv32p_soc.v`, `rtl/bus/axi_periph_bridge.v` | the fuse block as a fourth peripheral; parameters `FUSE_HASH`, `SECBOOT_GATE` (default off), `ROM_BASE`, `ROM_LIMIT`; output `boot_status[1:0]` |
| `fpga/secboot/secboot_rom.c`, `secboot_crt.S`, `link_rom.ld` | the boot ROM (C, start-up, linker script); `USE_ZKNH` picks the SHA-256 |
| `fpga/secboot/secboot_app.S`, `link_app.ld` | the demo application (a padded image at `0x8000_4000`) |
| `fpga/secboot/run_secboot.sh` | builds ROM and image, puts the image's digest in the fuse, runs the SoC in Icarus; options: image size, Zknh or plain, a flipped bit, a rogue ROM |
| `tests/formal/sva/secboot_props.sv`, `secboot.sby` | the proofs (CI: `tests/formal/run_sva.sh axi_fabric dcache_flat secboot`) |

## Measured boot, verified boot, roots of trust (generic terms)

- **Measured boot** records what ran: each stage hashes the next and logs or accumulates the digest; a verifier
  later checks the log. Nothing stops a bad image from running; it only leaves evidence.
- **Verified boot** (what this is) checks before running: the stage compares the image's digest, or a signature
  over it, with a trusted reference and refuses to run on a mismatch.
- **Root of trust:** the first piece of code and the first reference value cannot themselves be checked by
  anything earlier, so they must be immutable or protected: a mask ROM or write-protected memory for the code,
  one-time-programmable fuses for the key or digest. Everything later is trusted because the previous stage
  checked it: a chain of trust.
- **What a real root-of-trust chip adds:** one-time-programmable fuse arrays with lifecycle states (development,
  production, return-to-vendor) that move one way; public-key signature verification, so the reference is a
  public key and the image can change without changing the fuses; rollback counters; protected key storage and
  hardware crypto blocks that keys never leave; tamper and glitch sensors, redundant checks and randomised
  timing against fault injection; debug ports locked by lifecycle; secure update. This project has none of those.

## How it works

1. **Reset.** The core starts in the ROM (`RESET_PC`). The fuse block holds `FUSE_HASH` (a build-time
   parameter, the stand-in for OTP) and locks itself on the first clock after reset release: from then on a write
   to the reference is ignored and the lock cannot be cleared; a reset restores the parameter value.
2. **Measure.** The ROM hashes `APP_LEN` bytes at `APP_BASE` with SHA-256 using `sha256sig0/1` and `sha256sum0/1`
   (Zknh), or with the plain RV32IMC build for comparison. It reads `mcycle` around the hash and prints the count.
3. **Compare, in hardware.** The ROM writes the eight digest words to the CAND registers and writes STATUS = 1.
   The block grants BOOTED only if CAND equals the reference (and the lock is set); otherwise STATUS becomes 2
   (refused). STATUS changes only from 0, once, until the next reset. The comparison is not software: a ROM bug
   cannot turn a mismatch into a match.
4. **Gate.** With `SECBOOT_GATE`, the I-cache's request to memory is dropped when its address is outside
   `[ROM_BASE, ROM_LIMIT)` and STATUS is not BOOTED. A core that jumps early waits at the fetch: a safe halt.
5. **Jump or halt.** On BOOTED the ROM executes `fence.i` and jumps to the image. Otherwise it prints
   `REFUSED` and spins; STATUS = 2 is the signal for the red LED.

### Hooking it into the board top level

`boot_status[1:0]` leaves the SoC: `== 2'd2` drives the red LED, `== 2'd1` a green one. Build the board
configuration with `FUSE_HASH` set to the digest of the application image (the ROM prints it, and
`run_secboot.sh` writes it to `build/.../fuse.txt`), `SECBOOT_GATE = 1`, and `ROM_BASE/ROM_LIMIT` to the ROM's
window. The ROM must sit in memory the application cannot change (boot RAM initialised by the bitstream). The
tamper demo on the board flips a byte of the application in flash or in the image loaded over JTAG.

## On the Nexys A7 board (stage D6)

Same RTL for both bitstreams: `nexys_a7_top` with `SECBOOT_GATE=1`, `RESET_PC=0x8000_0000` (the core starts in
the ROM), `ROM_BASE/ROM_LIMIT = 0x8000_0000/0x8000_4000`, and `FUSE_HASH` = the SHA-256 of the genuine
application. With those parameters left at their defaults the board build is as before (the RGB pins are driven
low, the status is always 0).

| Piece | What it is |
|---|---|
| `fpga/secboot/build_board.sh good\|tampered` | builds the ROM (Zknh) and `secboot_app_board.S`, writes `image.hex` (ROM at word 0, the 1 KB application at `0x8000_4000`) and `fuse.txt`. `tampered` flips bit 3 of application byte 500 in the image; `fuse.txt` is still the genuine digest |
| `fpga/secboot/secboot_app_board.S` | the application: all GPIO pins to outputs, LEDs `0x00FF`, display `600d`, then `secboot app: running` and `DONE` on the UART, then padding to 1 KB |
| `fpga/secboot/vivado_secboot.sh good\|tampered` | image, then `scripts/vivado_board.tcl` with the generics (`-tclargs hex out_dir GENERIC=value ...`; no extra arguments gives the old build); output `build/secboot_<variant>/nexys_a7.bit` |
| `board/sim_secboot.sh good\|tampered`, `tb/tb_nexys_a7_secboot.v` | the board top level in Icarus with the image and the fuse; prints the UART, `boot_status`, RGB LEDs, LEDs and the decoded 7-segment display |

Outputs: `boot_status == 1` lights green and `== 2` lights red on **both** RGB LEDs, LD16 (pins N15/M16/R12) and
LD17 (N16/R11/G14); blue is never driven. With the gate on and the image refused, the display shows `dEAd`
(forced by the top level, since the application never ran); after a good boot the application writes `600d`. With SW15 up the display instead shows the static banner ` 8AU32P ` on all eight digits (`doc/board_bringup.md`, "Banner mode"), in both bitstreams.

**Simulated** (`board/sim_secboot.sh`, UART divisor 15, the dashboard in the design; the run takes about a minute):

| | good | tampered |
|---|---|---|
| UART | `secboot: hash 411899a0 cycles 0000c32b BOOT`, `secboot app: running`, `DONE` | `secboot: hash 94849c7a cycles 0000c32b REFUSED` and nothing more |
| `boot_status` | 1 | 2 |
| LD16 / LD17 (R,G,B) | 0,1,0 / 0,1,0 | 1,0,0 / 1,0,0 |
| LEDs 15:0 | `00ff` | `0000` |
| display | `600d` | `dead` |

The ROM's own `mcycle` count (0xc32b = 49,963) is within 0.04 % of the 49,981 measured between the marks below. **On the board (30 Nov 2026):** the serial text at 115200 matched the simulation for both images, including
`cycles 0000c32b`; the LED colours and the display were checked by eye.

**What is and is not protected in this board build.** The ROM and the application share the 128 KB block-RAM
SRAM (ROM in the first 16 KB). There is no JTAG-to-memory path in the design, so nothing can change the SRAM
while the board runs except the core itself; the SRAM contents arrive only with the bitstream. Before BOOTED the
only code that runs is the ROM and the fetch gate keeps everything else from being fetched (proved, above). After
BOOTED the application is ordinary code with write access to the whole SRAM, **including the ROM region**: the ROM
is not write-protected, and nothing here stops a booted application from overwriting it (it matters only until
the next reset, which restores the ROM from the bitstream). Whoever can load a bitstream controls the image, the
ROM and `FUSE_HASH` alike, so "tampered" in the demo means the application bytes differ from the digest in the
fuse, which is the case the demo is built to catch. The same limits as the list at the end apply: the fuse is a
parameter, not OTP.

## What was tested (simulation, Icarus)

`fpga/secboot/run_secboot.sh` (1 KB image; the image's digest is computed on the host with Python's `hashlib`
and the ROM, running Zknh on the core, must agree with it or the good image would be refused):

| Run | Expected | Result (Icarus, all four in CI) |
|---|---|---|
| good image, Zknh ROM | boots, application runs | pass: `BOOT`, digest agrees with the host's |
| one bit flipped (offset 500, bit 3), Zknh ROM | refused, application never runs | pass: `REFUSED`, the message `REFUSED` on the UART |
| last bit of the image flipped (offset 1023, bit 7), plain ROM | refused | pass: `REFUSED` |
| tampered image, **rogue ROM** that jumps to it anyway | the core hangs at the gate; the application never runs | pass: the run times out with the application's end-of-test store never made |

The Spike lockstep is **not** used for the ROM: Spike does not model the fuse block or the UART. The SHA-256 code
is the one the benchmark suite already checks in lockstep with Spike (`sha256_zk` in `tests/bench/run_bench.sh`),
and the ROM's digest is checked against the host's by the good-image run.

## Cost of the measurement

Cycles from `BENCH_MARK` to `BENCH_MARK` around the hash (the same code as `tests/bench/sha256*.c`), core clock
cycles in simulation:

| Image | Zknh | Plain RV32IMC | Speed-up |
|---|---|---|---|
| 1 KB (16 blocks) | 49,981 | 90,787 | 1.82× |
| 4 KB (64 blocks) | 186,507 | 341,854 | 1.83× |
| per 64-byte block | 2,844 | 5,231 | 1.84× |
| per byte | 44.4 | 81.7 | |
| **32 KB (extrapolated)** | **1.46 M** | **2.69 M** | |

The 32 KB row is a straight-line extrapolation from the two measured sizes (the cost is linear in the number of
blocks plus a fixed tail); it was not simulated, a 32 KB Icarus run being about half an hour. At 60 MHz that is
about 24 ms with Zknh and 45 ms without: a boot-time cost, not a runtime one.

## What the proofs say (`tests/formal/sva/secboot_props.sv`)

The bus into the fuse block and the I-cache's request into the gate are free inputs (any sequence of reads,
writes, addresses). Proved unbounded (k-induction with PDR, about 5 s):

- **P1** the reference cannot be rewritten once locked, and the lock cannot be cleared;
- **P2** STATUS moves only 0 → 1 or 0 → 2 and then never changes until a reset;
- **P3** STATUS = BOOTED implies candidate = reference and lock set;
- **P4** a fetch request outside the ROM window leaves the gate only when STATUS is BOOTED, hence only after the
  digest matched: execution cannot leave the ROM before the compare passes.

Cover statements show the properties are not vacuous (BOOTED and refused are both reachable; a write before the
lock does change the reference). Mutation check: removing the lock test from the reference write, or the
comparison from the status grant, makes the proof fail; removing the "status needs the lock" term does not,
because with the automatic lock the one open cycle is too early for a candidate to equal the reference (the term
matters if `AUTO_LOCK` is turned off).

Assumptions, exactly: reset applied once at the start and not again (the RTL's asynchronous reset is made
synchronous by `run_sva.sh`, as for the other proofs); the gate is on the I-cache's memory port, which is the
only path by which instructions reach the pipeline; the I-cache holds no application line at reset (its valid
bits are reset). The proof is about the hardware block. It says nothing about the ROM's software; a rogue ROM is
covered by the simulation above, not by the proof. It is a property of a small harness (fuse block plus gate), not
of the whole core.

## What this does **not** protect against

- **No signature.** The reference is a hash: whoever controls the fuse value (the bitstream, in this build)
  controls what boots. There is no key and no way to update the image without changing the reference.
- **No fault-injection hardening.** A voltage or clock glitch at the right moment could skip the status check or
  corrupt the digest. There are no redundant checks, no random delays, no sensors.
- **No rollback protection.** An old, validly measured image boots as readily as a new one.
- **Not a real OTP.** The "fuse" is a parameter in the bitstream; anyone who can reconfigure the FPGA can change it.
- **Not a protected ROM.** In the board build the ROM must be placed where the application and the JTAG path cannot
  change it; that is the board build's job and is not verified here.
- **Time-of-check to time-of-use:** the image is hashed from memory and then executed from the same memory; an
  attacker who can change memory between the two (a DMA master, a debug port) defeats it. This SoC has no DMA, but
  the point stands for any larger one.
- **Side channels** (power, EM, timing of the hash) are not considered.

Signature verification (a public key in the fuse, a signature over the image, a verifier that needs only public
data) is future work, as are a rollback counter and a hardened compare.

## Walkthrough

*What is it?* A boot ROM that refuses to run an image whose SHA-256 differs from a locked reference. *Why is the
compare in hardware?* A software compare is a branch an attacker (or a bug) can skip; making the hardware grant
the BOOTED status, and making the fetch path depend on it, removes the ROM's software from the trust decision.
*Why Zknh?* The same SHA-256 runs 1.8× faster with the sigma instructions, which is the boot time. *What was
proved, and what not?* Four properties of the fuse block and the gate, for all inputs and all depths; nothing
about the ROM's code or the physical attacks above. *What would a real chip add?* A signature, one-time-programmable
fuses with a lifecycle, a rollback counter, fault-injection hardening.
