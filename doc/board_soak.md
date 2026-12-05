# Board soak: randomised programs on the Nexys A7, checked against Spike

A soak runs thousands of constrained-random programs on the real core, on the board, for hours or days, and
compares each program's result with Spike's. It needs no new bitstream per program: a loader in the boot ROM takes
each program over the UART. (Before it every program cost an 11-minute build; a program can now also be swapped
into a routed build in about a minute, `doc/board_bringup.md`.)

## The pieces

| Piece | Where | What it does |
|---|---|---|
| Loader ROM | `board/soak/rom/` (`soak_crt.S`, `soak_rom.c`, `link_rom.ld`), `board/soak/build_rom.sh` | First 16 KB of the SRAM image (4.8 KB used). Receives a program, runs it, reports. |
| Board configuration | `rtl/board/nexys_a7_top.v` parameters `SOAK_BREAK_RESET`, `DASH_EN` | Both default off/on as before: every other build is unchanged. `SOAK_BREAK_RESET=1` lets the host reset the SoC with a serial BREAK. `DASH_EN=0` leaves the dashboard out (the simulations only). |
| Program generator | `board/soak/gen_soak.py` (blocks from `tests/random/gen_random.py`) | One seed gives one program, in one of seven configurations. |
| Host | `board/soak/soak.py` | The loop, Spike, the comparison, the JSONL log, the summary. `--sim` runs it on the board top level in Icarus. |
| Replay | `board/soak/replay.sh`, `replay.py` | Rebuilds a logged program and runs it again in simulation. |
| Simulation | `board/soak/tb_soak.v`, `sim_soak.sh` | The board top level with the host on the UART (files, as `fpga/kem`). |
| Stress firmware | `board/soak/kem_kat.c` (`soak.py --kem N`) | The ML-KEM-512 known-answer test under interrupts, self-checking. |

## Switches

SW14 up: the ROM waits for programs over the UART (**the soak**). SW14 down: the ROM prints one line and idles.
SW15 stays the banner switch (`doc/board_bringup.md`). The ROM reads SW14 once, at reset: change it, then press
CPU_RESET.

## The loader protocol

The frames of `fpga/kem` (`0xC3 | type | len u16 | payload | CRC-16`, `host.py`'s `crc16` and `frame` are reused).
Strictly lock-step: the ROM has one byte of receive buffer.

| Request | Reply | |
|---|---|---|
| `0x00` PING | `0x80` HELLO | `'S'`, version, ROM hash ok, SW14, SRAM KB. The ROM also sends one at reset. |
| `0x10` LOAD addr, bytes (up to 1 KB) | `0x90` ACK | Writes the SRAM at 0x8000_4000 to 0x8002_0000. |
| `0x11` RUN entry, exception handler, signature address, signature words, interrupt seed, interrupt minimum, interrupt mask, cycle budget | `0x91` RESULT | FENCE.I, then jumps to the entry. |
| `0x12` PEEK, `0x13` LED, `0x14` BAUD | | Debug read, set LEDs and display, switch the UART divisor. |

RESULT: status (0 done, 1 hang, 2 trap inside the ROM), whether the ROM's own text still hashes as at boot, cycles,
instructions retired, interrupts taken, the signature hash, the pc at a hang, 14 event-counter deltas (below) and the
signature words themselves. Bad CRC, unknown type, bad length and out-of-range addresses are NAKs.

The bitstream's UART runs at 115200 baud. `soak.py` then sends BAUD and moves both ends to 921600 (divisor 53,
0.5 % error: inside the tolerance of 8N1); after a reset it starts again at 115200. `--baud 0` stays at 115200.

## A program

`gen_soak.py` writes a program that runs at 0x8000_4000 (the ROM is below it, so the link addresses, and with them
every `auipc` result, are the same in Spike and on the board):

1. every register x1..x31 except the buffer base x8 gets a corner value;
2. `blocks` random blocks (arithmetic, dependent chains, loads and stores of every width, branches, compressed
   instructions, CSR accesses to `mscratch`, ecall/ebreak/misaligned/illegal traps that its own handler skips) run
   `reps` times over (outer loop on x27: the run is long enough for interrupts to land, the upload stays small);
3. interrupts off; x1..x31 and `mscratch` are stored after the 64-word data buffer;
4. `j ROM_DONE`.

The signature is those 96 words (the 64 buffer words and 32 registers). The ROM hashes them (`sig_hash`) and sends
the words too, so a mismatch names the register. Spike runs the same program with a stub in place of the ROM that
prints the 96 words through its host interface (`board/soak/stub_spike.S`).

Configurations (`gen_soak.CONFIGS`, chosen by seed): `mixed`, `alu`, `mem`, `branch`, `div` (multiply and divide
heavy), `rvc` (compressed heavy), `csr` (CSR and traps) and `amo` (A extension: LR/SC and AMOs; no trap blocks and no
timer interrupts, because a trap clears the reservation on the core and not in Spike; the programs are built for `rv32imac`).

## Interrupts that the architecture cannot see

The machine timer fires at pseudo-random intervals: xorshift32 seeded by `irq_seed`, period
`irq_min + (state & irq_mask)` cycles, the seed derived from the program's seed and logged (`irq_seed`, `irq_min`,
`irq_mask`). About 70 % of programs run with interrupts (`--irq-fraction`).

* mtvec points into the ROM. An exception (the generator's trap blocks) goes straight on to the program's handler
  through a `j` that the ROM patched at RUN (a jump needs no register). An interrupt saves **every register** in
  scratch RAM, runs the C handler on its own stack, restores the registers, `mepc`, `mcause` and `mtval`, and `mret`s.
  `mscratch` and `mstatus` are not touched. The interrupt count lives in the ROM's scratch, outside the signature.
* The scratch (0x400..0x7FF) is reached only through the low alias of the SRAM (`sw x5, 0x400(x0)`, no register
  needed to form the address), and the ROM never uses the 0x8000_04xx name of the same words: the data cache is
  write-through and tagged by full address, so one name per word keeps it coherent.
* So the signature must equal Spike's, which takes no interrupts.

## Watchdog and reset

With no interrupt seed the timer fires once, at the cycle budget; with a seed, the same handler checks the budget at
every interrupt. Past it, the ROM sends a HANG RESULT with the pc and returns to the loader. If the core is
wedged so that no interrupt is taken, the host times out and sends a serial BREAK: the soak build resets the SoC when
the receive line stays low for 2^20 clocks (21 ms). That is the only reset a program can reach without JTAG; the
clock, the MMCM and the buttons are not touched, and the SRAM keeps its contents. If the ROM's text was damaged (a
misbehaving core could scribble on it), `rom_ok` in RESULT says so, and only a new bitstream restores it.

## Coverage

At the end of each program the ROM reads `mhpmcounter3..16` (events 1..14 of `doc/performance_counters.md`) and
reports the difference from the start: load-use, multiply-use and CSR-use bubbles, multiply/divide busy,
mispredict flush, trap/MRET/FENCE.I cycles, I- and D-cache miss cycles, straddles, other, retired and mispredicted
conditional branches, I- and D-cache stalls begun. `soak.py` sums them and prints them per 1000 instructions in the
summary, with the interrupts taken, so a soak says what it exercised. The numbers include the ROM's own few hundred
cycles of start and end and the interrupt handlers, and are not compared with Spike (Spike reads the counters as 0).

## What a pass checks, and what it cannot

Checks: the architectural result of the whole program (all 31 registers, `mscratch` and the stored data) on the real
FPGA build, over minutes of continuous running; the pipeline under cache misses, mispredicts and forwarding
patterns that the generator reaches; the trap path; and that a timer interrupt at any point leaves no trace.

Cannot catch:

* **A bug shared with Spike.** The expected value is Spike's: if the core and Spike agree on a wrong reading of the
  specification, the soak passes. (The ISA tests, riscv-formal and the lockstep runs share the limit.)
* **Deliberate differences from Spike.** Spike has no timer and counts one cycle per instruction, so counters are not
  compared, and a program that reads `mcycle` or the timer could not be in the signature (the generator never does).
  The core does not implement everything Spike does (no user mode, no `time`); the generator avoids what differs.
* **Anything outside the generator.** Only RV32IMC and Zicsr, machine mode, loads and stores to one 256-byte buffer
  (the generator does not exercise the peripherals, wide address ranges, or instruction fetch from other pages), and the
  arithmetic extensions (Xbrvdsp, Zk) are not in it.
* **What the signature does not show.** Only the final registers, `mscratch` and the buffer: a wrong value that is
  overwritten before the end is invisible (the lockstep run in `replay.sh` catches those, in simulation).
* **Build-specific timing** is covered in the sense that a timing failure in this bitstream shows up as a wrong
  result, but only while the board is at the temperature and voltage of the run. Nothing here is a margin test, and a
  different bitstream (different placement) is a different experiment.
* **The loader's own correctness** is part of what is tested (a corrupt upload is caught by the CRC, and the ROM
  hash is checked at every result), but a failure there is reported as a mismatch of the program that exposed it.
* **Dashboard**: the simulations leave it out (`DASH_EN=0`); the bitstream keeps it, and it does not touch the core.

## Replay

`board/soak/replay.sh <log line | record.jsonl | soak_fail/seedN>` rebuilds the program from seed and generator
configuration, then (1) runs Spike, (2) runs the program on the bare core (`tests/isa/tb_isa.v`, no ROM, no
interrupts) in lockstep with Spike, instruction by instruction, (3) runs it on the board top level through the
loader with the logged interrupt seed. A failure's directory holds the assembly, the ELFs, both signatures and the log line.

## Found by the board soak: a stale branch prediction lost a divide

First board runs (seeds 1-120, 17 mismatches, the same 17 on a second run after a fresh load) found a core bug that
no earlier test reached, because it needs predictor state left by an earlier program.

* **Symptom.** A program passed alone and failed after others (seed 78 passed alone, as 77,78, failed as 76,77,78), with
  no interrupt, one byte of the signature wrong: `div x6, x13, x17` had not written x6, and the store of x6 stored the old value.
* **Reproduced in simulation** (`soak.py --sim --seed0 76 --count 3 --max-reps 100000 --max-blocks 1000 --board-irq`: the
  board's program sizes and interrupt settings; about 25 minutes in Icarus): seed 78 mismatched in the same word with the same
  values as on the board. The `--sim` defaults (2 repeats, 30 blocks, slower interrupts) do not reach the state.
* **Cause.** The branch predictor (BTB entries and 2-bit counters) is not reset between programs. A program's code at an
  address where an earlier program had a taken branch gets a "taken" prediction for a divide. `branch_mispredict_ex` counts
  a taken prediction on a non-branch as a mispredict and flushes. The flush also cleared the EX register on the first cycle
  of the divide, while the divider holds the instruction in EX (`stall_ex`, `valid_mem <= valid_ex && !stall_ex`): the divide
  never reached MEM and never retired. `rtl/core/brv32p_core.v`, `branch_mispredict_ex`.
* **Fix.** The mispredict of a non-branch is not taken while `muldiv_busy`; it fires on the cycle the divide leaves EX.
* **Result.** With the fix, seeds 76, 77, 78 in one simulation all match (before: 78 mismatched). The ISA and directed suites (at the time of the soak fix, the whole runner had 147 tests: 141 passed in lockstep, 3 were not applicable; the other 6 are the Xbrvdsp tests whose Spike plugin is not built here, and they pass without lockstep), 40 random streams and 20 with the A extension pass in lockstep.
* **Test.** `tests/directed/btb_alias_div.S` trains a taken branch at one address, overwrites it with `div`, `divu`, `rem`,
  `remu` in turn (FENCE.I after each) and checks the results; it fails on the core before the fix.
* **Why Spike, lockstep and the cold replay did not see it:** they start from an empty predictor. The soak sees what
  earlier programs left behind, which is the part of the machine state a single-program test never has.

## Found by the board soak: Spike dropped a load reservation (a reference artefact, not a core bug)

The overnight run's `amo` configuration (about 54,000 programs) had 12 signature mismatches, about 1 in 4,500. All of them
were the reference model, not the core.

* **Symptom.** An `sc.w` that follows its `lr.w` (same address) wrote `rd = 1` (failed) in Spike and `rd = 0` in the core.
  Seed 264081: `lr.w a6,(s3)` is Spike commit 5000 and the `sc.w.aqrl a6,t2,(s3)` right after it is commit 5001.
* **Cause.** `sim_t::step` in Spike calls `yield_load_reservation()` every `INTERLEAVE` (5000) instructions, even with a
  single hart, so an LR at the end of a quantum loses its reservation. An SC may fail spuriously, so both outcomes are
  legal; the core keeps the reservation (it has no reason to drop it), and a deterministic comparison needs the same
  outcome on both sides.
* **Evidence.** `board/soak/sc_quantum.py` over the Spike commit log of the first eleven failing programs found a failing SC
  whose LR lies on the other side of a 5000-commit boundary in every one (1 to 4 per program; for example seed 264081 at
  commits 5000/5001, seed 10377 at 40000/40002). With the patched Spike the expected signature hash equals the hash
  the board returned in all eleven (see `tools/spike_patches/README.md`); the twelfth (seed 378537, found after that check) shows the same pattern (LR at commit 25,000, SC at 25,002).
* **Fix.** `tools/spike_patches/0001-single-hart-keep-reservation.patch` skips the yield when there is one processor. The
  CI applies it when it builds Spike; `soak.py`, `replay.py` and `tests/random/run_random.sh` use
  `~/.local/opt/spike-soak/bin/spike` when it exists. With the stock Spike, `soak.py` reports such a program as
  `ref_sc_quantum` (kept apart from `mismatch`) after re-running Spike with a commit log for the mismatching AMO program only.

## Results on the board (30 Nov to 1 Dec 2026)

* **First runs, core before the fix** (bitstream from PR #66): seeds 1-120, 17 mismatches, the same 17 after a fresh load;
  seeds 1-443, 49 mismatches. Cause: the stale prediction above.
* **Core fixed** (commit 0e0b32c, soak bitstream rebuilt: timing met, WNS +0.565 ns at 50 MHz): the same 443 programs (same
  expected signature hashes) 443/443 match, including all 49 former failures; seeds 1-450 with the A-extension configuration 450/450.
* **Overnight** (seed 1000 upward, all eight configurations, random interrupts on about 70 % of programs; the run was stopped at 09:08:39
  on 1 Dec; totals summed over every record of the run's JSONL log): 431,759 programs (431,747 match), 21.7 billion instructions
  (21,710,008,095), 84.0 billion cycles (83,993,585,980), 19.54 million interrupts taken (19,542,934), about 52,000 programs an hour
  (the host's last printed summary, 09:08:31, said 431,650 programs; the log holds 109 more that ran before the stop). **0 mismatches in the seven configurations
  without the A extension, 0 hangs, 0 errors.** The A-extension configuration (about 54,000 programs) had 12 mismatches (about 1 in 4,500 of its programs), all a
  reference-model artefact, not the core: Spike drops a single hart's load reservation every 5,000 instructions (its interleave
  quantum), so a store-conditional just after a load-reserved across that boundary fails in Spike and succeeds on the core; both are
  legal. For 11 of them the core's signature equals that of a Spike patched to keep the reservation (`tools/spike_patches/`, PR #68);
  the 12th (seed 378537) shows the same pattern in Spike's commit log (load-reserved at commit 25,000, store-conditional at 25,002).
  This replaces an interim figure taken at 08:16 (386,425 programs). The programs, instructions, cycles and interrupts are counted from
  the loader's replies, that is, measured by the board.
  The full log (16.9 MB) stays on the host; an extract (the start, the 12 mismatch records, the first and last progress blocks, and the
  full log's size and sha256) is committed as
  [board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt](board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt).

## Results in simulation (30 Nov 2026, before the board runs)

* `soak.py --sim` on the board top level through the loader (UART divisor 7, programs of 12-14 blocks, up to 60 repeats): 12 programs
  (seeds 10-21) first run: 8 matched, 4 mismatched. Cause: `mscratch` keeps the previous program's value (0xff) while Spike starts at 0;
  fixed by `csrw mscratch, x0` at the program start (a loader-induced difference, not a core fault). Seeds 17-20 re-run: 5/5 match.
  So 12/12 programs match Spike after the fix, 37 interrupts taken in total, all invisible.
* `replay.sh` on seed 20 (rvc, 3 reps, interrupt seed 3095687973): Spike hash equals the log's, bare-core lockstep MATCH 525
  instructions, board-top run through the loader matches Spike. REPLAY PASS.
* The ML-KEM stress program (`soak.py --kem 1`) builds (13.9 KB image) but did not finish in Icarus within 40 minutes; it is
  untested in simulation and untested with interrupts. Treat its first board run as its test.
* Bitstream `build/soak/nexys_a7.bit` (Vivado 2025.2, one thread, with the dashboard): all timing constraints met, WNS +0.220 ns,
  WHS +0.056 ns, 14,296 LUTs (22.6 %), 34 block RAM tiles.
* Throughput: not measured on the board. By arithmetic, a 1-2 KB image at 921600 baud takes about 0.2 s plus a few ms per run,
  and Python (gcc, Spike) about 0.3 s, but with three prefetch workers the UART is the limit: an estimate of 2000-5000 programs
  an hour. The simulation's 30 programs an hour is Icarus, not the board.

## Running it

Build and run in simulation (Icarus; only while `uptime` shows a load under 6):

    board/soak/sim_soak.sh
    board/soak/soak.py --sim --count 12 --log /tmp/sim.jsonl

Bitstream: `board/soak/vivado_soak.sh` (one full Vivado run; take a heavy slot first) writes `build/soak/nexys_a7.bit`.
On the board (the main session's steps): see the report that came with the pull request, and `board/soak/soak.py --help`.
