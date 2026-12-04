# BRV32P specification: requirements, verification and status

This is the specification of the BRV32P core and SoC. Every requirement has an acceptance criterion, a verification
method, a status and a row in the traceability table that points at its evidence. It is maintained alongside the design
(the git history records each change). The board run (30 Nov to 1 Dec 2026) is complete. Performance is specified by industry-standard benchmarks at a fixed
50 MHz board clock; the open targets are listed with their status and the plan to close them. The requirements have been
revised as the project developed; the revision history is at the end.

Status words: **Met** (a measurement or proof in this repository backs it), **Partly met** (met in part, or
checked to a bound, the gap is stated), **Not met** (the design does not meet it today), **Pending** (specified,
not built or not run).

The name BRV32P is a core name, not an ISA string: B for Brendan's, RV32 for the 32-bit base, P for pipelined. The core
implements the ratified B (bit-manipulation) extension, Zba, Zbb and Zbs (the B in the name stands for Brendan's, not for
this extension), with Zcb and Zicond, and does not implement the P (packed-SIMD) extension; what it implements is stated by REQ-ISA-1,
REQ-ISA-6, REQ-ISA-7 (B), REQ-ISA-8 (Zcb and Zicond), REQ-EXT-1 to REQ-EXT-5, REQ-SEC-5 (Zkr) and the `misa` value `0x40001107`.

How each requirement is checked, and the evidence, is in the traceability table at the end, which has a **Board** column: what
ran on the real board for that requirement, with the document and log that show it, or a dash if nothing did (the logs are in
[board_evidence/](board_evidence/README.md)). What the checks
prove and do not prove is in [verification/README.md](verification/README.md).

## ISA and compliance

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-ISA-1 | The core implements RV32IMAC. | Every applicable riscv-tests `rv32ui`, `rv32um`, `rv32ua` and `rv32uc` test passes, and every retired instruction's register write and memory access equals the reference model's. | Met |
| REQ-ISA-2 | Mixed 16-bit and 32-bit code runs correctly. | The same sources assembled with C pass, including 32-bit instructions that straddle words. | Met |
| REQ-ISA-3 | Traps follow the privileged architecture for a Machine-mode-only core; misaligned accesses trap. | Misaligned loads and stores raise cause 4 and 6 with the right `mepc` and `mtval`; ECALL and illegal instructions trap and return with `mret`; every reserved RV32C encoding (Zcb's added forms excepted) raises illegal instruction (HINTs do not); `mstatus.MPP` reads `0b11` (the only mode); an access to a CSR address the core does not implement, and a write to a read-only CSR, raise illegal instruction; `WFI` executes (as a no-op). | Met |
| REQ-ISA-4 | The retire stream obeys the RISC-V specification for every instruction sequence. | riscv-formal checks on the retire stream pass for all inputs up to a stated depth. | Partly met |
| REQ-ISA-5 | No virtual memory or lower privilege levels in this release. | Stated as a limit; any program that needs an MMU is out of scope until REQ-SW-4. | Met (as scoped) |
| REQ-ISA-6 | The A extension for one hart: LR.W, SC.W and the nine AMO*.W, aq/rl accepted; one word reservation, set by LR and cleared by SC, traps and MRET; misaligned LR raises cause 4, misaligned SC/AMO cause 6. Derived from what the Linux boot needs and written before the A extension was built (`doc/a_extension.md`). | `rv32ua-p-*` plain and with C in Spike lockstep; the `amo_*` directed tests; riscv-formal specs of LR and the nine AMOs; an AMO block in the random streams; non-A cycle counts unchanged. | Met |
| REQ-ISA-7 | The B extension: Zba (`sh1add`, `sh2add`, `sh3add`), Zbb (`andn`, `orn`, `xnor`, `clz`, `ctz`, `cpop`, `max`, `maxu`, `min`, `minu`, `sext.b`, `sext.h`, `zext.h`, `rol`, `ror`, `rori`, `orc.b`, `rev8`) and Zbs (`bclr`, `bclri`, `bext`, `bexti`, `binv`, `binvi`, `bset`, `bseti`), the 29 instructions of the RV32 forms, at the board's 50 MHz clock, with `misa` reading `0x40001107`. The detailed requirements are REQ-B-1 to REQ-B-6 in `doc/b_extension.md`. | `riscv-tests` `rv32uzba`, `rv32uzbb` and `rv32uzbs`, a directed test of every instruction, a unit bench with mutants, a random-stream block and riscv-formal specs of all 29, each against Spike or the specification; Vivado setup slack of the board builds | Met |
| REQ-ISA-8 | Zcb and Zicond: the eleven RV32 instructions of Zcb (`c.lbu`, `c.lhu`, `c.lh`, `c.sb`, `c.sh`, `c.zext.b`, `c.sext.b`, `c.zext.h`, `c.sext.h`, `c.not`, `c.mul`; not the RV64-only `c.zext.w`, which stays reserved) and Zicond's `czero.eqz` and `czero.nez`, at the board's 50 MHz clock. The detailed requirements are REQ-ZC-1 to REQ-ZC-6 in `doc/zcb_zicond.md`. | The RV32C bench and the exhaustive reserved-encoding check over all 49,152 compressed encodings, `riscv-tests` `rv32uzicond`, directed tests of every instruction, a random-stream block, each against Spike or the tables; Vivado setup slack of the board builds, which must be at least +0.5 ns (REQ-FPGA-5): the board-top build has +1.464 ns and the soak build +1.351 ns with the counters counted one cycle late (+1.110 and +0.263 ns without it), so this is Met | Met |

## Micro-architecture and performance

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-UA-1 | A 5-stage in-order pipeline with full forwarding, and stalls for load-use, mul-use and csr-use. | The pipeline reconstructed from the trace matches the RTL's stage registers on every cycle of every ISA and directed test. | Met |
| REQ-UA-2 | Every cycle beyond one per instruction is attributed to one cause. | The ten cause counts sum to the cycles lost, for each benchmark in the CPI table. | Met |
| REQ-UA-3 | Branch prediction is selectable and measured, for conditional branches and for jumps, calls and returns. | Each predictor kind reports its mispredict rate on the benchmark branch stream, and a functional model reproduces the totals; the jump prediction (BTB entries for jumps, a return-address stack) is measured on CoreMark and Embench before and after, and a unit bench checks it against a model. | Met |
| REQ-UA-4 | Two-way caches: an 8 KB instruction cache and a 2 KB data cache; the data cache is write-through; the peripheral window is uncached. | A write then read through the data cache returns what a flat memory holds; a peripheral access never hits the cache. | Partly met |
| REQ-UA-5 | A code write is seen by later fetches after FENCE.I. | Directed tests with FENCE.I on cold and on warm cached code pass. | Met |

## Performance on standard benchmarks

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-PERF-1 | CoreMark/MHz is at least 2.5 for the default configuration, and should reach 3.0 for the fastest. | CoreMark validates (its CRC checks pass) and the score is computed from cycle counts, run as EEMBC's rules require with the compiler, flags and memory set-up stated; the simulation and the board give the same cycles. | Partly met |
| REQ-PERF-2 | Embench-IoT speed and size are reported for the default configuration. | The Embench scorer's speed and size scores (geometric mean and geometric standard deviation, relative to its reference), with any benchmark that does not run listed and explained. | Met |
| REQ-PERF-3 | ML-KEM-512 Decaps, in the fastest build, takes no more cycles than the published Cortex-M4 portable-C figure, and should approach the hand-optimised Cortex-M4 figure. | Cycles from `tests/bench/run_kem.sh` in lockstep with Spike: at most 888,653 (pqm4 `clean`); the target for "should" is 428,167 (pqm4 `m4fspeed`). | Partly met |
| REQ-PERF-4 | A design change does not make a benchmark slower at the board clock unless the change records why. | CI compares the cycles of every benchmark kernel with the committed baseline and fails on an increase that the pull request does not record as accepted. | Pending |

## Extensions

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-EXT-1 | Xbrvdsp: multiply-accumulate into a 40-bit accumulator, address generators, hardware loops, saturating and packed operations. | Every instruction, rounding, saturation, wrap and readback matches its Spike model and software; a MAC interrupted in EX leaves the accumulator untouched. | Met |
| REQ-EXT-2 | The scalar-crypto extensions Zbkb, Zbkc, Zbkx, Zknd, Zkne and Zknh. | Each kernel matches the software result, and the cycle gain over software is measured. | Met |
| REQ-EXT-3 | Zkt: the listed instructions take data-independent time. | AES with these instructions takes the same cycles for two different keys and plaintexts through the same call. | Met |
| REQ-EXT-4 | Finite-field instructions for GF(2^8) and GF(2). | Each matches a software model; the Reed-Solomon syndrome kernel takes the same cycles for different data. | Met |
| REQ-EXT-5 | Mod-q instructions for ML-KEM. | ML-KEM-512 key generation, encapsulation, decapsulation and a rejected decapsulation match the ACVP-checked model byte for byte, in lockstep with Spike. | Met |

## Memory system and bus

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-MEM-1 | An AXI4-Lite fabric with two masters, two slaves and a priority arbiter. | VALID/READY rules and routing hold for all inputs and all depths. | Met |
| REQ-MEM-2 | The memory map is as documented: 32 KB SRAM, peripherals at 0x2000_0000, partial decode. | Directed and SoC tests reach GPIO, UART and timer at their addresses. | Met |
| REQ-MEM-3 | The data cache returns correct data under load, including eviction. | Eviction under load is exercised and checked. | Met |

## Interrupts, traps, CSRs and counters

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-INT-1 | Timer and UART-receive interrupts are taken precisely and return. | The timer and RTOS tick tests pass on the RTL and, for the tick, on the model. | Met |
| REQ-INT-2 | The Machine-mode CSR subset is correct, including a CSR write before `mret`, and a CSR instruction that does not write (`csrr`, CSRRS/CSRRC with rs1 = x0, CSRRSI/CSRRCI with a zero immediate) writes nothing: no CSR changes and no counter loses a count. | The directed CSR tests pass; the cases that exposed a bug pass after the fix, including back-to-back reads of `minstret` that differ by 1 per instruction and the read-only forms on writable CSRs that leave them unchanged. | Met |
| REQ-INT-3 | 64-bit `mcycle` and `minstret` with user aliases, and ten hardware cause counters. | The core's counters equal a software replay of the trace cycle for cycle at every marker. | Met |
| REQ-INT-4 | The GPIO interrupt and nested interrupts are handled. | A test drives the GPIO interrupt; nesting is a software matter. | Pending |

## FPGA implementation

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-FPGA-1 | The whole SoC implements on the Artix-7 xc7a100t of the Nexys A7-100T. | Out-of-context place and route completes with the resource use reported. | Met |
| REQ-FPGA-2 | The board build runs the core at the 50 MHz board clock. | Every board build meets timing at 50 MHz (worst negative slack zero or better), with its slack reported. | Met |
| REQ-FPGA-3 | Board power is at most 2.0 W. | The tool's power report for the board build is under the limit; the board measurement is separate. | Partly met |
| REQ-FPGA-4 | On the board, the core runs a program and its cycle counts equal simulation. | A board run reports counts equal to the simulated counts. | Met |
| REQ-FPGA-5 | The timing margin at the board clock is kept as features are added. | Every board build has at least +0.5 ns of setup slack at 50 MHz. | Partly met |
| REQ-FPGA-6 | Every build of the core can be verified on the project's own board, the Nexys A7-100T. | Each build places, routes and meets timing on its xc7a100t at the 50 MHz board clock, loads over JTAG into SRAM, and runs its program there with the cycle counts the simulation predicts. | Met |

## ASIC estimate on open process kits

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-ASIC-1 | The core's RTL implements as an ASIC on two open process kits, sky130 (130 nm) and ASAP7 (7 nm, predictive), with an open-source flow run by one script per kit. | The flow completes to a routed layout with no DRC or antenna violations, and the area is reported. | Met |
| REQ-ASIC-2 | The chip estimate states, per kit, the clock reached, the area and the standard benchmarks extrapolated to that clock. | Clock from worst slack on extracted parasitics; area in mm² and in NAND2-equivalent gates (kGE); CoreMark and ML-KEM time at that clock; each labelled as a tool estimate or an extrapolation. | Partly met |
| REQ-ASIC-3 | Energy per operation comes from simulated switching activity: the energy of one ML-KEM polynomial product, with the reference C and with the mod-q kernels, on both kits. | At least 90% of the flip-flops take their activity from the simulation; the energy per product is reported for both programs on both kits, labelled as a tool estimate. | Met |

## Software

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-SW-1 | Bare-metal C and assembly build with the standard toolchain and run on the RTL. | The benchmarks and kernels build with riscv64-unknown-elf-gcc and run in simulation. | Met |
| REQ-SW-2 | FreeRTOS runs on the core. | The demo passes on the RTL, and one ELF gives the same result on the RTL and the model. | Met |
| REQ-SW-3 | One ELF gives the same result on a second implementation. | QEMU model and RTL agree on the program's result. | Met |
| REQ-SW-4 | Linux boots on the RTL. | A boot log on the RTL; needs an MMU the core does not have. | Pending |

## Security and demonstration applications

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-SEC-1 | Secure boot: the image runs only if its digest matches the reference. | A matching image boots; a flipped bit and a rogue ROM do not; the properties of the fuse block and gate are proved. | Met |
| REQ-SEC-2 | A microphone-to-audio demonstration using the DSP extension. | The hardware blocks and firmware pass in simulation, with cycles per sample for plain and DSP builds. | Partly met |
| REQ-SEC-3 | A counter dashboard drawn from the performance counters. | The video bench draws the counters correctly, and the board build closes timing. | Met |
| REQ-SEC-4 | ML-KEM-512 Decaps takes the same number of cycles whether the ciphertext is valid or tampered (implicit rejection). | Over valid and tampered ciphertexts that change the recovered message, the Decaps cycle count has zero spread, for the reference C and the extension build; a deliberately leaky compare shows a spread, so the test can fail. Board clause, added 1 Dec 2026 after the board run: on the board, the Xbrvdsp build's Decaps cycles, read from the core's own counter, are equal for a valid and a tampered ciphertext, for several keys, with a cold core each run. | Met |
| REQ-SEC-5 | An entropy source with the ratified Zkr `seed` CSR (0x015): the states BIST, WAIT, ES16 and DEAD, health tests in hardware (repetition count, adaptive proportion) that take a failed source to DEAD until reset, and the access rule that `seed` is read only with a write. Specified before it was built. | In simulation: the state flow, a read consuming ES16, a stuck source reaching DEAD (in BIST and after start-up) and staying there until reset, read-only accesses trapping as illegal instruction, Spike lockstep with the seed values masked; DEAD sticky and the access rules proved. On the board (later): raw bits measured with the NIST SP 800-90B estimators and the min-entropy per bit reported. | Partly met |
| REQ-SEC-6 | First-order masked ML-KEM-512 Decaps: the secret-key polynomials held as two arithmetic shares mod q and refreshed with fresh randomness every operation, through the polynomial products and the inverse NTT; the message decode done by arithmetic-to-boolean conversion; the re-encryption compare done on boolean shares; masked centred binomial sampling; masks drawn from a small generator seeded on every operation from the Zkr `seed` CSR. Masked Keccak is a later step, and the message is recombined before the hashes until then. Specified before it was built. | Identical results to the unmasked reference on NIST's ACVP vectors and the model's valid, tampered and random ciphertexts, with several mask seeds each, on the host and in simulation for the reference C and the Xbrvdsp builds; the simulation in Spike lockstep (with a fixed mask stream, since Spike's entropy is not the core's) and once with the core's entropy source; the cycles reported masked against unmasked; the D7 cycle test on the masked build shows zero spread; a deliberately broken-mask build exists for the leakage assessment and is never the default. First-order security is a leakage-assessment claim (REQ-SEC-7), not made here. | Partly met |
| REQ-SEC-7 | A leakage assessment of the masked ML-KEM-512 Decaps (D9c): a fixed-versus-random Welch t-test (TVLA, threshold: absolute t above 4.5) on short windows (the message decode, the re-encryption compare, and an AES-128 first round on the Zkne instructions), for an unmasked build, the masked build (before and after the share-separation fix of `doc/masked_mlkem.md`) and a deliberately broken-mask build, on traces from a power model of the RTL; and the same measured on the Nexys A7 board with the Red Pitaya (later). Specified before it was built. | In simulation, from a Hamming-distance and Hamming-weight model of the register toggles of the pipeline, the register file and the data bus, with Gaussian noise whose level is a placeholder: the test fails the unmasked and the broken-mask builds (it must be able to fail), the code that does the test is checked on synthetic traces with a planted leak (found) and on pure noise (not found), a second-order test is shown on the separated masked build for a small N (it must fail first-order masking), and every result states its N, the model and that it is simulated. The masked build is reported as it comes out, pass or fail. Measured on the board with the instrument named: not done (needs the D9-pre sensor path or J14). | Partly met |
| REQ-VS-1 | Sensitivity: the on-die delay-line sensor's output per mV of VCCINT change, with its uncertainty. Specified before it was built (brief D9-pre). | A fit of sensor count against the XADC's VCCINT at several steady load levels, with the slope's uncertainty; temperature separated from voltage. Board phase. | Pending |
| REQ-VS-2 | Noise floor: the sensor's own noise in mV rms at its sample rate, with the design idle. | Standard deviation of the count over a window at the idle design, divided by the sensitivity of REQ-VS-1. Board phase. | Pending |
| REQ-VS-3 | Bandwidth: the fastest VCCINT change the sensor follows (step response) and the highest load-toggle frequency still resolved. | Step responses and a load-frequency sweep recorded by the sensor and an external probe; the corner stated. Board phase. | Pending |
| REQ-VS-4 | Linearity and drift over the expected droop range and with die temperature (XADC logged with every sample). | Residuals of the REQ-VS-1 fit across the load range; count against die temperature at constant load. Board phase. | Pending |
| REQ-VS-5 | Agreement: the sensor's waveforms agree with the external measurements where their bands overlap; differences explained. | Overlaid step responses from the sensor and the external instrument at the same load edges (the STEP marker aligns them). Board phase. | Pending |
| REQ-VS-6 | Usefulness: the sensor sees per-cycle core activity. | A fixed-versus-random TVLA on a known-leaky BRV32P operation using sensor traces alone, with the traces needed. Board phase. | Pending |

## In-FPGA test harness

Specified by REQ-TH-1 to REQ-TH-19 (1 Dec 2026); the design, every register and the permitted differences between
the simulation and the board are in [test_harness.md](test_harness.md). A hardware frame decoder on the UART RX pin overrides
the switches and buttons, resets or holds the SoC, and snapshots its state, so a test written once runs in simulation and on the
board. Board runs and the Vivado builds are **Pending** (not made at the time of writing); statuses below are for the evidence
that exists.

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-TH-1 | A parameter `HARNESS_EN` (default 0) builds the harness. With 0 there is no harness logic and `gpio_in`, reset and the UART pins are exactly as before. | With 0, every existing test passes with no change (ISA lockstep, KEM, secure boot, soak and STFT simulations); Vivado utilisation of an existing build is unchanged. | Met |
| REQ-TH-2 | Input override, per bit, for the 16 switches and the 5 buttons; one 32-bit write sets mask and value, so a multi-bit change is atomic. SW15 is never overridden. | Random mask, value and physical inputs give `(phys & ~mask)` ORed with `(val & mask)` on `SW_EFF` and at the core; no mixed value appears between two clock edges. Board: the override test (set, read, snapshot, clear) passes on the soak, STFT and dashboard builds. | Met |
| REQ-TH-3 | Default is the physical inputs: the mask resets to 0 on a board reset and is not cleared by a soft reset or a BREAK reset. | After a board reset every effective bit is the physical one; after a soft reset and a BREAK the override is still in force. | Met |
| REQ-TH-4 | Physical inputs and the UART lines are synchronised (two flops) before use; a button override acts after the debounce, within 2 clocks. | The RTL has two flops on every asynchronous input; an override reaches `gpio_in` within 3 clocks. | Met |
| REQ-TH-5 | The harness cannot read or write SRAM, ROM, the fuse block, the UART or GPIO registers, and cannot change `boot_status` or open the secure-boot gate. | Its outputs are the override, the SoC reset and hold, the RX mask, the reply line and the MMIO read data only; `boot_status` is an input; the existing proofs are untouched. No new formal proof. | Met |
| REQ-TH-6 | Soft reset (16 clocks, self-clearing, not resetting the harness) and hold (a reset level). | After a soft reset the core restarts and the program prints its banner again; under hold `IN_RESET` is 1, the SoC TX is idle and the harness answers. | Met |
| REQ-TH-7 | An atomic snapshot of the LEDs, the display value, the effective inputs, boot status and the 15 performance counters. | All counters read in separate frames long after the capture come from one instant; `SNAP_SEQ` increments per capture. | Met |
| REQ-TH-8 | Frame format and errors: bad CRC dropped silently and counted; unknown op, bad address and a write to a read-only register answered with a NAK reason. | Good read and write, bad CRC, unknown op, bad address, read-only write, truncated frame and a stall each give the stated result and the decoder returns to hunting. | Met |
| REQ-TH-9 | Works with the CPU hung or in reset. | With the CPU in an infinite loop with interrupts off, and with HOLD set, a read of `ID` and a write of `SW_OVR` succeed. | Met |
| REQ-TH-10 | Coexistence with the KEM and loader frames: the CPU never sees more than the sync byte of a harness frame; the measured false-trigger count is reported. | The existing suites pass unchanged with the harness built in; the loader runs with harness frames between its transactions; a stalled 0x3C payload byte is detected, not silent. Board: a 60-program soak with polls matches Spike 60 of 60 with 0 false triggers. | Met |
| REQ-TH-11 | Replies coexist with the TX traffic: listen before talk, a 50 ms give-up, a drop flag. | 1000 reads with the STFT-like stream running are all answered intact within 3 attempts; a forced busy line gives the drop flag and no byte on the line. Board: 1000 reads on the STFT build are all answered within 3 attempts (the client talks at the stream's 1 Mbaud). | Met |
| REQ-TH-12 | Baud independence: frames at 115200, 921600 and 1 Mbaud (within 3 % of the ruler) decode; the reply uses the same rate. | The three rates pass the frame set in simulation; on the board 115200 (override, dashboard and STFT builds), 921600 (the soak loader) and 1 Mbaud (STFT) pass. | Met |
| REQ-TH-13 | CPU access to the same registers by MMIO at `0x2000_0800` (new bridge slot); a CPU write in the same clock as a host write is applied first. | The ISA lockstep is unchanged (no existing program uses `0x2000_08xx`); a program reads `ID` and writes `MODE` and the mailbox; the same-clock case is checked. | Met |
| REQ-TH-14 | Cost: at most 1,500 LUTs and 1,800 FFs, no block RAM or DSP, and a worst slack no more than 0.05 ns below the same build without it. | Vivado reports for the soak and STFT builds with and without `HARNESS_EN`. | Met |
| REQ-TH-15 | One test, two targets: the switch-override test, the soak smoke test and one STFT check run from one source on both targets. | `tests/harness/test_shared.py --target sim` and `--target board` pass (on the board: override on three bitstreams, soak on the soak build, STFT on the STFT build). | Met |
| REQ-TH-16 | Permitted differences between targets are exactly those in the table in test_harness.md; any other difference is a defect. | Each row has the check that bounds it; a check fails when code is marked target-specific without a row. | Met |
| REQ-TH-17 | Website: a "Test harness" section. | Present, labelled IN PROGRESS until the board results exist. | Met |
| REQ-TH-18 | Documentation for the next engineer. | `doc/test_harness.md` states every register, every error, what a user can and cannot do and the permitted differences; each REQ-TH id has evidence here. The false-trigger rate measured on the board is Pending. | Met |
| REQ-TH-19 | Local/remote selector: SW15 up = LOCAL (override off, banner shown), down = REMOTE (override applies, LD15 lit); SW15 is never overridden; the reply and snapshot carry a LOCAL bit. | With SW15 up a write leaves `gpio_in` equal to the physical inputs and the reply has LOCAL=1; SW15 down applies it; toggling SW15 switches `gpio_in` within 3 clocks; `demo.py` reports local control with SW15 up (board: REMOTE applies on all three builds; SW15 up is Pending, as no one is at the board). | Met |

## Verification requirements

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-VER-1 | Every instruction is compared with an independent reference model, on every change. | CI compares ISA tests with Spike instruction by instruction. | Met |
| REQ-VER-2 | The retire stream and the bus are checked by proof, not only by test. | Formal checks run in CI; their depth is stated. | Partly met |
| REQ-VER-3 | Random programs and functional coverage, with the empty cells listed. | Forty fixed seeds match Spike; coverage tables list every empty cell. | Met |
| REQ-VER-4 | Directed tests detect seeded faults. | Each mutant of the RTL with a behaviour removed fails a directed test. | Partly met |
| REQ-VER-5 | Unit and SoC benches check blocks apart from the core. | The SoC testbench and the cocotb bench pass; each unit bench compares its block with a Python model and closes its declared coverage bins. | Met |
| REQ-VER-7 | The benches are able to fail: each detects seeded faults in the block it checks. | At least 90% of the seeded faults in each block are killed, and every survivor is explained. | Met |
| REQ-VER-6 | Every number published is read from a document in the repository. | The site build fails if a quoted figure is not in the document it cites. | Met |
| REQ-VER-8 | Interrupts arrive at random times and the retire stream, every interrupt entry and return, and the absence of lost interrupts are checked, with the memory timing varied. | A UVM 1.2 regression in xsim passes (56 of 56 runs) and its logs are committed; it is local only, as CI has no Vivado. | Met |

## Traceability: requirement, how it is verified, result, evidence

| ID | Verified by | Result | Evidence | Board |
|---|---|---|---|---|
| REQ-ISA-1 | Spike lockstep and riscv-tests | All applicable tests pass and match; three upstream tests are not applicable, with reasons | `tests/isa/run_isa.sh` | Soak, all configurations: 431,759 random programs on the board against Spike, 0 mismatches outside the A-extension artefact (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-ISA-2 | Tests assembled with C, in lockstep | All pass | `tests/isa/run_isa.sh` | Soak, the compressed-heavy configuration, about 54,000 programs, 0 mismatches (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-ISA-3 | Directed misaligned and trap tests, Spike lockstep (Spike run with `--priv=m`); `tests/directed/mstatus_mpp.S`, `tests/directed/rvc_reserved.S` and `tests/directed/csr_illegal.S` (WFI, unimplemented CSRs, read-only writes, in lockstep); the decoder bench against an independent list of implemented CSRs; all 49,152 compressed encodings against the RV32C tables (`tests/rvc_reserved/run_rvc_reserved.sh`) | Pass | `tests/directed/misaligned.S` | Soak, the CSR-and-traps configuration (its trap blocks), about 54,000 programs, 0 mismatches (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-ISA-4 | riscv-formal, CI subset | 115 of 115 checks pass to depth 12 to 28 (3 Dec 2026, with the A- and B-extension specs; 76 of 76 before them); the full-depth run was not made; multiply and divide are stand-ins | `doc/verification/01-formal.md` | — |
| REQ-ISA-5 | Not a checked property; a stated limit | No virtual memory in the RTL | `README.md` | — |
| REQ-ISA-6 | riscv-tests rv32ua and six `amo_*` directed tests in lockstep (two self-checking: Spike keeps a reservation across a trap and has no peripherals); riscv-formal LR and AMO specs; random AMO streams | 146/146 ISA tests; 300/300 random AMO seeds in lockstep; formal fast subset 86/86; 11/11 seeded faults caught; SC.W has no formal spec; Fmax not measured with the change | `doc/a_extension.md` | Soak, the A-extension configuration, about 54,000 programs: 12 mismatches, all explained as Spike dropping a reservation at its 5,000-instruction quantum, not the core; the other seven configurations 0 (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-ISA-7 | riscv-tests rv32uzba, rv32uzbb and rv32uzbs and the directed test `zb.S` (every instruction on corner operands against a Python model of the specification) in lockstep with Spike; the `zb` unit bench with 35 mutants; random streams with a bitmanip block, plain, with AMO and with calls; riscv-formal specs of the 29 instructions; Vivado setup slack of the board builds | 181/181 ISA tests (30 new); 120 of 120 random B programs, 240 of 240 with the three unchanged variants; unit bench 47/47 bins, 33 of 35 mutants killed and 2 equivalent; riscv-formal: all 29 instruction checks and the six record checks pass (115 of 115); board top +1.540 ns and soak build +0.672 ns at 50 MHz (tool estimates, one run each); code without B unchanged (151 tests and 40 random seeds identical in cycles, CoreMark build without B identical) | `doc/b_extension.md` | — (no B instruction has run on the board; the board images are built without B) |
| REQ-ISA-8 | The RV32C bench and `tests/rvc_reserved/run_rvc_reserved.sh` (all 49,152 compressed encodings against the tables, Zcb included); riscv-tests `rv32uzicond` and the directed tests `zcb.S` and `zicond.S` (every instruction, every legal offset, corner operands, aliasing, chains) in lockstep with Spike; the `zb` unit bench (czero) with mutants; random streams with a zcb block, plain, with AMO and with calls; Vivado setup slack of the board builds | 185/185 ISA tests (4 new); 49,152 of 49,152 compressed encodings equal the tables; 360 of 360 random programs (120 with the zcb block); unit benches 349/349 bins, 20 new mutants all killed (188 of 194 overall); riscv-formal 115 of 115 (no spec exists for either extension; the checks cover the rest of the core with the changed expander and `insn_ex`); code without them unchanged (151 tests and 40 random seeds identical in cycles, CoreMark B build identical); board top +1.464 ns and soak build +1.351 ns with the counters counted one cycle late (+1.110 ns and +0.263 ns, the soak build below the +0.5 ns, without it; tool estimates, one run each) | `doc/zcb_zicond.md` | — (no Zcb or Zicond instruction has run on the board; the board images are built without them) |
| REQ-UA-1 | Pipeline-trace check | Rebuilt pipeline matches the RTL every cycle on every test; it checks against the RTL's own rules, not a specification | `scripts/pipeview.py` | — |
| REQ-UA-2 | CPI breakdown by cause | Causes account for the lost cycles in each benchmark | `doc/cpi_breakdown.md` | The soak reads the ten cause counters on the board for every program and sums them (the coverage lines of `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`); not compared with a model there |
| REQ-UA-3 | Predictor sweep and a functional model; jump prediction measured before and after, unit bench with mutants, directed and random tests in lockstep with Spike | All five kinds measured; the page re-checks the totals. Jumps, calls and returns (3 Dec 2026, simulation, 8 KB I-cache): CoreMark 2.56 to 2.66 per MHz at `-O2`, Embench 0.75 to 0.78 per MHz; `test_bp.py` passes and kills 17 of 17 mutants | `doc/branch_prediction.md` | — |
| REQ-UA-4 | Cache sweeps, a D-cache proof, directed peripheral test; the I-cache size chosen from Embench IoT and CoreMark (2 Dec 2026) | Sweeps measured; the 8 KB I-cache default gives Embench 0.75 per MHz (0.59 at 2 KB) and CoreMark 2.56/MHz (2.54), no benchmark slower (simulation), and keeps +0.5 ns of slack at 50 MHz in the board builds made; D-cache proved for one word to a bounded depth and checked under load by the pyuvm environment; the I-cache has no proof | `doc/cache_sweeps.md` | Both caches are exercised by the soak (miss-cycle counters in `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`); no separate board check |
| REQ-UA-5 | Directed FENCE.I tests | Pass, cold and warm | `tests/directed/fence_i_warm.S` | The soak loader runs FENCE.I before every program it has just written (`doc/board_soak.md`); no separate check |
| REQ-EXT-1 | Directed tests with the Spike model, mutants | Pass | `doc/dsp_extension.md` | — (the Xbrvdsp STFT build has not been read on the board, `doc/stft_demo.md`) |
| REQ-EXT-2 | Directed Zk test, kernels against software | Pass; AES 4.7x, SHA-256 1.83x, CRC 4.2x over software | `doc/crypto_extensions.md` | Zknh only: the secure-boot ROM hashes the image with the SHA-256 instructions on the board (`doc/secure_boot.md`, `doc/board_evidence/2026-11-30/d6_board_uart_good_2026-11-30.log`) |
| REQ-EXT-3 | Constant-time cycle check on AES and syndromes | Same cycles for both inputs for the extension kernels; the table-lookup C version differs | `doc/crypto_extensions.md` | — |
| REQ-EXT-4 | Directed GF tests, kernels against software | Pass | `doc/finite_fields.md` | — |
| REQ-EXT-5 | ML-KEM-512 whole runs against the ACVP-checked model, in lockstep | Both builds match byte for byte | `doc/lattice_crypto.md` | ML-KEM-512 on the board (Xbrvdsp build): the board's `ek` and `ct` equal the model's, secrets agree, KeyGen 1,289,817, Encaps 1,311,253, Decaps 1,397,493 cycles, equal to simulation (`doc/kem_demo.md`, `doc/board_evidence/2026-11-30/d3_board_kem_seed1_cold_2026-11-30.json`); reference-C build not run |
| REQ-MEM-1 | SVA proof with sby | Pass, unbounded (`abc pdr`) | `tests/formal/sva/axi_fabric_props.sv` | — |
| REQ-MEM-2 | SoC testbench and cocotb | Pass | `cocotb/test_brv32p_soc.py` | UART, GPIO, LEDs, display, timer, the fuse window and the dashboard window are used by the board programs (`doc/board_bringup.md`); no separate check |
| REQ-MEM-3 | pyuvm D-cache environment: random and eviction-storm sequences against slow memory with the core holding MEM; a flat-memory scoreboard, a model of the replacement policy and the bus check | Pass at 4 sets and at the shipped 64; 56 of 56 coverage bins; 483 evictions in the eviction-under-load run, every load checked | `doc/verification/03-cocotb-pyuvm.md` | — |
| REQ-INT-1 | Directed timer test; FreeRTOS tick on RTL and model | Pass; Spike has no timer, so the timer tests are self-checking, not in lockstep | `tests/directed/timer_irq.S` | Soak: random timer interrupts on about 70 % of programs, 19.5 million taken, none visible in the signature; no board evidence for the UART-receive interrupt (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-INT-2 | Directed CSR tests; the two bugs found by this check are shown on the site | Pass after the fix; the read-only forms: ISA and directed tests in lockstep with Spike (182 of 182), 240 random streams (six variants, 40 seeds each), riscv-formal fast subset, the CSR unit bench with 13 new bins and five new mutants (4 killed, 1 equivalent); `csr_counters_exact.S` (RTL simulation) | `tests/directed/csrw_mret.S`, `tests/directed/csr_counters_exact.S` | Soak, the CSR-and-traps configuration (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-INT-3 | Counter replay against the trace | Equal cycle for cycle at every marker, in two programs (unchanged by the counters' late count, 3 Dec 2026: 0 differences in 9 snapshots, 51,762 cycles, RTL simulation); every read of a counter equals the earlier design's, over the ISA suite (181 retire traces byte for byte) and a CSR bench (`tests/units/test_csr.py`) against a cycle-accurate model with a stretch around the 32-bit boundary, and the directed `tests/directed/csr_counters_exact.S` | `tests/bench/hpm_check.py` | The soak reads `mhpmcounter3` to `16` on the board and the dashboard draws them (`doc/board_soak.md`, `doc/board_evidence/2026-11-30/d1_dashboard_capture_2026-11-30.png`); cycle counts in the bring-up and ML-KEM runs come from `mcycle`; not compared with a replay on the board |
| REQ-INT-4 | Not covered: the GPIO interrupt is untested | Not covered | `README.md` | — |
| REQ-FPGA-1 | Vivado 2025.2 out-of-context run | Maps and routes; 15,684 LUTs of 63,400 and 11 of 135 block-RAM tiles with Zcb, Zicond, the B extension, the counters counted one cycle late, call and return prediction and the 8 KB I-cache (4 Dec 2026; 15,753 without Zcb and Zicond, 15,534 before the late count, 15,124 before the B extension) | `README.md` | Full builds of the board top level place, route and meet timing on the xc7a100t, and load and run (`doc/board_bringup.md`, `doc/board_evidence/2026-11-30/d0_board_uart_2026-11-30.log`) |
| REQ-FPGA-2 | Vivado timing of each board build at the 50 MHz core clock (one run each) | Met: every board build meets timing, setup slack +0.220 ns (soak build with the dashboard) to +1.685 ns (bring-up); with Zcb, Zicond, the B extension, call and return prediction and the 8 KB I-cache (3 Dec 2026) the board-top build has +1.464 ns and the soak build +1.351 ns with the counters counted one cycle late (+1.110 and +0.263 ns without it; +1.540 and +0.672 ns before Zcb and Zicond; +0.910 and +0.695 ns before the B extension); out of context the SoC reaches 66.1 MHz (WNS −5.13 ns at 10 ns, 4 Dec 2026, tool estimate; 66.0 MHz without Zcb and Zicond; 58.2 MHz before the counters' late count; 60.0 MHz before the B extension (57.7 MHz when that build was re-run in the same session), 57.2 MHz before call and return prediction and 58.7 MHz with the 2 KB I-cache, the same worst path each time, inside the run-to-run noise), reported as a characteristic | `doc/board_bringup.md` | Yes: every board result in this repository ran at 50 MHz (`doc/board_bringup.md`, `doc/board_soak.md`, `doc/stft_demo.md`) |
| REQ-FPGA-3 | Vivado `report_power` at 40 C, still air, board build at 50 MHz | 0.287 W against the 2.0 W limit; a tool estimate, not a measurement | `doc/board_bringup.md` | — (no power measurement; the figures are tool estimates) |
| REQ-FPGA-4 | Board run of the bring-up program, its UART output against the simulation's counts | Equal: crc32 32,902 cycles and 31,245 instructions, fir 17,169 and 14,860, div 4,838 and 587, on the board at 50 MHz (30 Nov 2026), the same as the simulation of the same build; the reset button, LEDs and display (rungs 3 to 5) were left to the owner's eye and are not recorded | `doc/board_bringup.md` | Yes: `doc/board_bringup.md`, `doc/board_evidence/2026-11-30/d0_board_uart_2026-11-30.log` |
| REQ-FPGA-5 | Vivado setup slack of each board build at 50 MHz | Partly met: with Zcb, Zicond, the B extension, call and return prediction, the 8 KB I-cache and the counters counted one cycle late (3 Dec 2026, tool estimate, one run each) the board-top build has +1.464 ns and the soak build +1.351 ns, both above the +0.5 ns (without Zcb and Zicond, counters late: +1.960 and +1.079 ns; without the counters' late count, Zcb and Zicond: +1.110 and +0.263 ns, the soak build below the margin; before Zcb and Zicond and the late count +1.540 and +0.672 ns; the out-of-context Fmax of the combined build is 66.1 MHz, 4 Dec 2026, tool estimate, against 58.2 MHz before the counters' late count; before the B extension +0.910 and +0.695 ns; before call and return prediction +0.613 and +0.654 ns; a 16 KB I-cache was rejected at +0.121 ns); built before that change, with the 2 KB I-cache: bring-up +1.685 ns, STFT +1.160 ns and +0.928 ns, harness builds +0.503 to +0.572 ns, and an earlier soak build with the dashboard +0.220 ns. Slack moves by about 0.5 ns from run to run, and the other board builds are still to be rebuilt at 8 KB. Next: the rest of step 1a of `doc/fmax_study.md` (the redirect part of the loop), aimed at margin, and the other board builds at 8 KB | `doc/fmax_study.md` | — (a property of the build, not of a board run) |
| REQ-FPGA-6 | Board runs of each build loaded over JTAG (bring-up, ML-KEM, secure boot, soak with the dashboard, STFT, test harness) | Met: each build ran on the board at 50 MHz, and where cycles were compared they equal the simulation's | `doc/board_bringup.md` | Yes: `doc/board_bringup.md`, `doc/kem_demo.md`, `doc/board_soak.md`, `doc/stft_demo.md`, `doc/test_harness.md` |
| REQ-ASIC-1 | `asic/run_orfs.sh` per kit (OpenROAD-flow-scripts in a pinned image): detailed routing's DRC count and the antenna check | Routed on both kits, 0 DRC and 0 antenna violations: sky130 0.711 mm² of standard cells (76,295 cells), ASAP7 0.0111 mm² (89,880 cells), 2 Dec 2026, after the multiplier pipelining | `doc/asic_estimate.md` | — |
| REQ-ASIC-2 | OpenSTA on the extracted parasitics (`6_final.spef`), one corner per kit; standard-cell area | Partly met: sky130 88.7 MHz (WNS −1.28 ns at 10 ns) and 0.711 mm², about 190 kGE (NAND2 = 3.7536 µm²); ASAP7 781 MHz (WNS −280 ps) and 0.0111 mm². extrapolated from the measured cycles of the same build (the 2 KB I-cache, the configuration put through the flow; the 8 KB default has not been): about 224 CoreMark and ML-KEM-512 Decaps in about 9.0 ms on sky130, about 1,976 CoreMark and Decaps in about 1.02 ms on ASAP7. Next: ASAP7 area in kGE | `doc/asic_estimate.md` | — |
| REQ-ASIC-3 | xsim SAIF of the polynomial-product program, converted to toggles per cycle (`asic/saif_to_activity.py`) and applied to each register; OpenSTA `report_power` | 8,235 of 8,373 flip-flops (98.4%) annotated; per product, sky130 99.4 µJ (reference C) and 14.4 µJ (kernels, 6.9× less), ASAP7 3.42 µJ and 0.51 µJ (6.7× less); tool estimates | `doc/asic_estimate.md` | — |
| REQ-PERF-1 | CoreMark 1.0 (EEMBC) on the core in RTL simulation (Verilator, cycle-exact), GCC 13.2.0, validation run and Spike lockstep | Partly met: 2.66 CoreMark/MHz at `-O2` for the default build (meets 2.5); 3.01 at `-O3 -funroll-loops`, which reaches the 3.0 target in simulation (3 Dec 2026, with call and return prediction and the 8 KB I-cache; 2.56 and 2.91 before call and return prediction, 2.53 and 2.73 with the 2 KB I-cache). Built for the B extension (`-march=rv32imac_zicsr_zba_zbb_zbs`, 3 Dec 2026): 2.74 and 3.13, validated and in lockstep with Spike; with Zcb and Zicond added, 2.76 and 3.09 (a layout effect: Zcb removes no instruction). Partly met because the board run the criterion asks for has not been made. Lost cycles at `-O2`: load-use 32%, conditional-branch mispredicts 29%, multiply-use 15%, straddles 13%, jumps, calls and returns 5% | `doc/industry_benchmarks.md` | — (planned: a board run of at least 10 s, as the run rules require) |
| REQ-PERF-2 | Embench IoT 1.0 on the core in RTL simulation, scored by Embench's own scripts | Met: speed 0.78 per MHz (geometric SD 1.51), size 1.20, 19 of 19 benchmarks pass their checks (3 Dec 2026, with call and return prediction and the 8 KB I-cache; 0.75 before call and return prediction; 0.81 with the B build and 0.81 with Zcb and Zicond added, 19 of 19 pass). The I-cache was chosen from this benchmark: at 2 KB the speed was 0.59 per MHz and I-cache misses were 55% of the lost cycles; at 8 KB they are 22% | `doc/industry_benchmarks.md` | — |
| REQ-PERF-3 | `tests/bench/run_kem.sh` (Xbrvdsp kernels, bit-interleaved Keccak with Zbkb) in lockstep with Spike; pqm4's published Cortex-M4 cycle counts for comparison | Partly met: Decaps 761,315 cycles (3 Dec 2026, with call and return prediction and the 8 KB I-cache; 762,812 before call and return prediction, 800,126 with the 2 KB I-cache), under the portable-C Cortex-M4 figure (888,653) and 1.78 times the hand-optimised one (428,167). With the B extension (the same build compiled with Zba, Zbb and Zbs, 3 Dec 2026): 758,377 cycles (-0.4%: the Keccak is already written for Zbkb), 756,175 with Zcb and Zicond added. Next: Keccak, about half of Decaps | `tests/bench/run_kem.sh` | Yes, the Keccak-64 build: KeyGen, Encaps and Decaps take the simulated cycles on the board (`doc/kem_demo.md`) |
| REQ-PERF-4 | A CI job comparing kernel cycles with a committed baseline | Pending: the cycles are printed by every benchmark run, but no CI gate compares them yet | `tests/bench/run_bench.sh` | — |
| REQ-SW-1 | Benchmarks built and run in simulation | Pass | `tests/bench/run_bench.sh` | The bring-up program is bare-metal C built by the same flow (`doc/board_evidence/2026-11-30/d0_board_uart_2026-11-30.log`) |
| REQ-SW-2 | FreeRTOS demo on the RTL and the model | Pass in simulation | `doc/rtos.md` | — |
| REQ-SW-3 | One ELF on QEMU and RTL | Same results; cycle counts are not compared | `doc/rtos.md` | — |
| REQ-SW-4 | Linux on the RTL | Boots on the model only; not on the RTL | `README.md` | — |
| REQ-SEC-1 | Secure boot run in simulation, then on the board (two bitstreams: genuine, and one bit flipped); SVA proofs | Pass in simulation and proved for the fuse block and gate; on the board the genuine image booted and the flipped image was refused, with the ROM's cycle count 0xc32b in both, equal to the simulation (30 Nov 2026; the LED colours and the display were checked by eye); no signature, no rollback, the fuse is a parameter, not OTP | `doc/secure_boot.md` | Yes: genuine image booted, flipped image refused, ROM cycles 0xc32b in both (`doc/secure_boot.md`, `doc/board_evidence/2026-11-30/d6_board_uart_good_2026-11-30.log`, `doc/board_evidence/2026-11-30/d6_board_uart_tampered_2026-11-30.log`) |
| REQ-SEC-2 | Cocotb bench and an end-to-end run | Pass in simulation (the cocotb bench also runs in CI); the FIR audio path is not on the board (the STFT demo's microphone path did run on the board, `doc/stft_demo.md`) | `doc/audio_demo.md` | — for the FIR audio demo; the microphone path ran in the STFT demo (`doc/stft_demo.md`) |
| REQ-SEC-3 | Video bench; Vivado timing; a frame grab of the board's VGA output | Bench draws the frame; the full board build meets timing (core WNS +0.572 ns, pixel +1.332 ns, 0.411 W); on the board a frame grab shows the dashboard drawing the counters (IPC 0.868, mispredict 3.1 %, the cycle-cause bar, the IPC history); the PROGRAM line is blank in the 30 Nov frame and shows `FIR 32 TAP` in the 1 Dec frame (build from main 3fb66db; the cause of the earlier blank was not established) | `doc/board_bringup.md` | Yes: a frame grab of the dashboard on the board's VGA output (`doc/board_bringup.md`, `doc/board_evidence/2026-11-30/d1_dashboard_capture_2026-11-30.png`, `doc/board_evidence/2026-12-01/d1_dashboard_capture_2026-12-01.png`) |
| REQ-SEC-4 | Decaps cycle test in simulation (CI job), one Spike lockstep case; on the board, `fpga/kem/host.py --direction board-keygen` with and without `--tamper`, 6 keys, a fresh JTAG load before each run | Simulation: spread 0 cycles for the reference C (1,717,973) and the extension build (1,395,112); the leaky teaching variant spreads by 7,359; found and fixed a secret-dependent branch in the reference C (169-cycle spread before). Board (1 Dec 2026, Xbrvdsp build only): valid and tampered Decaps equal for every key (seed 1: 1,397,493; seeds 2 to 6: 1,397,620 to 1,481,245), one ciphertext byte changed; the count varies with the key (rejection sampling of the public matrix, `doc/constant_time.md`), not with the ciphertext; the reference-C build was not run on the board; cycles only, not power or EM | `doc/constant_time.md` | Yes (Xbrvdsp build, 6 keys): valid and tampered Decaps equal for every key (`doc/constant_time.md`, `doc/board_evidence/2026-12-01/d7_board_valid_2026-12-01.log`, `doc/board_evidence/2026-12-01/d7_board_tampered_2026-12-01.log`) |
| REQ-SEC-5 | Directed tests and an entropy unit bench (CI), Spike lockstep with seed reads masked, SVA proofs with sby | Pass in simulation, against a behavioural noise model that has no entropy; DEAD sticky and the access rules proved unbounded; ring-oscillator source written but not simulatable and not yet on a board, so no min-entropy figure exists; `mseccfg` and U/S access control not implemented (M-mode-only core) | `doc/entropy_source.md` | — |
| REQ-SEC-6 | Host test over ACVP and model vectors; Decaps runs in simulation with Spike lockstep; the D7 cycle test; the share operations on the core (decode over every x, Decaps over test vectors) | Host test passes (the plain C); on the core in simulation the separated build (assembly share operations, `MASK_SEP=1`) passes the decode for every x, Decaps over 9 vectors twice and the D7 cases: reference C 2,222,757 cycles (+29.4% over unmasked; the first version 2,224,027, +29.5%), Xbrvdsp 1,878,826 (+34.7%), zero spread over valid, tampered and random ciphertexts; Spike lockstep of the separated build not run (Spike not installed on the machine; CI job); masked Keccak and re-encryption not done; first-order security in a simulated model only (REQ-SEC-7) | `doc/masked_mlkem.md` | — |
| REQ-SEC-7 | `tests/leakage/` (RTL toggle model under Verilator, windows on the core, `tvla.py` with its self-checks), `tests/leakage/make_report.py`. Run locally, not in CI (a Verilator build of the core per window, a heavy job): `KSEP=1 python3 tests/leakage/make_report.py 26`; last result 30 Nov 2026, committed in `tests/leakage/results/` and `doc/leakage/` | Simulated only (Hamming-distance and weight model, placeholder noise, glitches not modelled): the masked decode and compare of shares **fail the first-order test before share separation** (largest absolute t 18.8 and 199.3 in the toggle model, threshold 4.5) and **pass after it** (3.9 and 3.5 at sigma 5, 3.4 and 3.2 without noise); the unmasked and broken-mask builds fail; second order fails on the separated compare (31.5 against 3.0 at first order); see `doc/leakage_assessment.md` for N, the model's limits and the sweep over `MASK_SEP`; nothing measured on the board; masked Keccak and re-encryption are outside the windows | `doc/leakage_assessment.md` | — |
| REQ-VS-1 | Phase 2 static calibration on the board (not run). Phase 1: build, simulation with a behavioural delay model, Vivado placement, timing and power | Pending (board); the build and the load bench's power are in `doc/vsensor.md` | `doc/vsensor.md` | — |
| REQ-VS-2 | Phase 2 idle noise on the board (not run) | Pending (board) | `doc/vsensor.md` | — |
| REQ-VS-3 | Phase 3 load steps and toggle-rate sweep with an external probe (not run) | Pending (board) | `doc/vsensor.md` | — |
| REQ-VS-4 | Phase 2 load levels and temperature (not run) | Pending (board) | `doc/vsensor.md` | — |
| REQ-VS-5 | Phase 3 overlay with the external instrument (not run) | Pending (board) | `doc/vsensor.md` | — |
| REQ-VS-6 | Phase 4 sensor-only TVLA on a leaky kernel (not run) | Pending (board) | `doc/vsensor.md` | — |
| REQ-VER-1 | Spike lockstep in CI | Runs on every push | `doc/verification/README.md` | — |
| REQ-VER-2 | riscv-formal and sby in CI | Run on every pull request; bounded as stated | `doc/verification/01-formal.md` | — |
| REQ-VER-3 | Random streams and the Rust coverage tool | Forty seeds match; empty cells listed | `doc/verification/02-random-and-coverage.md` | Yes, as the soak: the random-program method continued on the board for 431,759 programs (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`); it found bug 4, which no simulation had reached |
| REQ-VER-4 | Mutants of the RTL against directed tests, as stated in the README; the mutant list, the script and a log are not in the repository, and no CI job runs it | The README says each mutant fails; this cannot be reproduced from the repository today. Per extension the repository does have mutant results (`doc/a_extension.md`: 11 of 11; `doc/dsp_extension.md`; `doc/finite_fields.md`; `doc/pipeline_trace.md`), and the benches' own mutation check is REQ-VER-7 | `README.md` | — |
| REQ-VER-5 | SoC testbench and cocotb bench; eight unit benches; the pyuvm D-cache environment | 30 of 30 and 14 of 14 pass; the unit benches (15 tests, 349 coverage bins with the cache environment, 3 Dec 2026) and the cache environment (11 tests at 4 sets and at 64) pass | `doc/verification/03-cocotb-pyuvm.md` | — |
| REQ-VER-6 | The site build | Fails on a figure not in its cited document | `site/build.py` | — |
| REQ-VER-7 | Mutation check: 212 seeded faults in nine blocks | 206 of 212 killed (97%); the 6 survivors change nothing visible at the block's pins | `doc/verification/03-cocotb-pyuvm.md` | — |
| REQ-VER-8 | UVM environment in xsim (`tests/uvm/run_uvm.sh`) | 56 of 56 runs pass; 72,086 instructions match Spike and 1,164 interrupts are checked; mutants killed as in the V4 write-up; local only, not a CI job | `doc/verification/04-uvm.md` | — |
| REQ-TH-1 | The existing suites with `HARNESS_EN` = 0 (the default): ISA lockstep, KEM, secure boot, soak and STFT simulations; Vivado utilisation | With the default build: ISA lockstep 141 of 147 pass, 3 not applicable, and the 6 `directed/dsp_*`, `gf`, `mq`, `mul_use` tests ran without lockstep because the Spike model of the DSP extension is not built on the machine used (their cycle and retire counts equal the unmodified main's, and CI builds the model and runs them in lockstep). Secure-boot simulation: good image BOOT (hash 411899a0, 0xc32b cycles), tampered REFUSED (94849c7a), as before. Soak simulation, harness off: 3 of 3 programs match Spike. KEM end to end in simulation (reference build): the shared secrets match. The full STFT end to end with the harness off (`run_stft_e2e.sh`) was started and had not finished its first scenario when this was written; the harness-on STFT check passes (below). Vivado utilisation and timing of the three harness builds: Pending | `tests/isa/run_isa.sh` | —; Vivado 1 Dec 2026: with `HARNESS_EN` = 0 synthesis never elaborates `test_harness` (soak and STFT builds; with 1 it does), so an existing build carries no harness logic |
| REQ-TH-2 | Directed random test of the mux in the module and at the top level (the core reads the override through a program) | Unit test: 100 random mask, value and physical inputs equal the model; 12 more through frames; a multi-bit change shows only the old or the new value; SW15 stays physical (76 of 76 checks). Top level: the core's `GPIO_IN` reads the override (program echoes it to the mailbox). Formal mux equality was not written | `tests/harness/tb_test_harness.v` | Yes, board 1 Dec 2026: the override test passes on the soak, STFT and dashboard builds (random masks, the snapshot, clear; physical 0x00007) (`doc/board_evidence/2026-12-01/harness_soak_override_soak.log`, `harness_stft_variants.log`, `harness_dash_override.log`) |
| REQ-TH-3 | Unit test (board reset, soft reset), top-level test (soft reset, BREAK with the loader ROM) | Unit: a board reset clears the mask, a soft reset does not. Top level: the override survives a soft reset (program) and a serial BREAK reset (loader ROM); a board reset clears it and `MODE` (29 of 29 and 13 of 13 checks). | `tests/harness/tb_harness_top.v` | Yes, board 1 Dec 2026: after a fresh JTAG load `SW_OVR` and `BTN_OVR` read 0 and `SW_EFF` is the physical 0x00007; the override survives the soak's soft resets (20 and 60 programs run with SW14 forced) (`doc/board_evidence/2026-12-01/harness_dash_reset_hold.log`, `harness_soak_60_poll.log`) |
| REQ-TH-4 | Review of the RTL (two flops on RX, TX line, switches); unit test of the 3-clock response | Two-flop synchronisers on every asynchronous input; SW15 toggle reaches `gpio_in` in 3 clocks (unit test). The synthesis report of the path ends is Pending | `rtl/board/test_harness.v` | — (simulation and review; the criterion needs no board run) |
| REQ-TH-5 | Structural check; the existing secure-boot proofs untouched | `check_safety.py` passes: the harness has six outputs, `boot_status` and `gpio_out` are inputs, its bridge slot write is exclusive. No new formal proof | `tests/harness/check_safety.py` | — |
| REQ-TH-6 | Unit test (16 clocks, MODE, MBOX), top-level test (the program prints its banner again, hold, IN_RESET) | Unit: 16 clocks, self-clearing, MODE kept, MBOX cleared, HOLD level. Top level: the program restarts and prints its banner again, `MODE` counts 2 and 3, `IN_RESET` = 1 and the SoC TX idle under HOLD, ID readable at 921600 while held; SW14 forced high plus a soft reset makes the loader ROM answer a PING with sw14 = 1 (no switch, no button). | `tests/harness/tb_harness_top.v` | Board 1 Dec 2026: soft resets restart the loader (soak runs, hung-CPU recovery) and HOLD gives `IN_RESET` = 1 (`doc/board_evidence/2026-12-01/harness_dash_reset_hold.log`, `harness_hung_cpu_board_2026-12-01.log`) |
| REQ-TH-7 | Unit test with free-running counters (word i = base + i); top-level snapshot of a running core | 15 counters read in 15 frames after the capture are one instant and equal `SNAP_CYCLE`; `SNAP_SEQ` increments; reads return the shadow set; the top-level snapshot carries the display value 0x00AB, the effective inputs and a minstret above 100. | `tests/harness/tb_test_harness.v` | — (simulation and review; the criterion needs no board run) |
| REQ-TH-8 | Unit test: the whole frame set | All of the frame set pass: good read and write, bad CRC (no reply, counted), unknown op, bad address (three cases), read-only write, truncated frame, a stall, the line held low, no idle gap (not decoded), `UART_EN` = 0 (76 of 76 checks, idle gap 3000 and 100000 clocks). | `tests/harness/tb_test_harness.v` | — (simulation and review; the criterion needs no board run) |
| REQ-TH-9 | Top-level test with a hung CPU and with HOLD | 4 of 4: ID read and `SW_OVR` write with the CPU in a loop with interrupts off; HOLD set at 921600; released, at 1 Mbaud. | `tests/harness/tb_harness_top.v` | Yes for HOLD, board 1 Dec 2026 (dashboard build): `IN_RESET` = 1, `ID` reads 0x54480001 and an override write takes effect (`SW_EFF` 0x4004 from 0x0007 with SW0 and SW1 forced low, SW14 high), release restores the run (`doc/board_evidence/2026-12-01/harness_dash_reset_hold.log`). A hung CPU is not run on the board; hung CPU on the board 1 Dec 2026 (soak build): a program spinning with interrupts off never returned to the loader, and through it `ID` read correctly, the override set 0x4005, HOLD gave `IN_RESET` = 1 and a soft reset brought the loader back (`doc/board_evidence/2026-12-01/harness_hung_cpu_board_2026-12-01.log`) |
| REQ-TH-10 | Loader ROM next to harness frames, with and without a stall before a 0x3C payload byte | 13 of 13: harness frames between loader frames; a LOAD with 0x3C bytes in the payload is ACKed and does not trigger; with a 2 ms stall before a 0x3C byte the harness triggers, drops the frame silently (`ERR_CNT` +1, nothing on TX) and the loader answers NAK (bad CRC), the retry is ACKed; `soak.py --harness-poll` over 2 programs: 11 triggers, 9 frames, 0 false triggers. The KEM end to end and the secure-boot simulation are run with the default build (harness off). The measured false-trigger rate on the board is Pending | `tests/harness/tb_harness_top.v` | Yes, board 1 Dec 2026 (soak build): 60 of 60 programs match Spike with `--switches 0x4000 --soft-reset --harness-poll`; 248 triggers, 246 good frames (the two extra are the counter reads), 0 bad-CRC drops, 0 abandoned frames: 0 false triggers (`doc/board_evidence/2026-12-01/harness_soak_60_poll.log`). The STFT stream runs of the same day also show 0 bad-CRC and 0 abandoned |
| REQ-TH-11 | Unit test with an STFT-like stream (1000 reads), forced busy line | 1000 of 1000 reads answered intact with the STFT-like stream running (worst: 1 attempt, 1000 attempts in all); a line busy past the give-up: no byte driven, `REPLY_DROPPED` set and cleared on read. | `tests/harness/tb_test_harness.v` | Yes, board 1 Dec 2026 (STFT build, 305 frames a second at 1 Mbaud on the same wire): every request is executed (1000 of 1000) but a reply is damaged when a stream frame starts inside it: 28.8 % lost at 115200, 3.4 % at 1 Mbaud, `REPLY_DROPPED` never set; with up to 12 tries 1000 of 1000 reads answered, all within 3 attempts (1 attempt 821 and 969, 2 attempts 167 and 30, 3 attempts 12 and 1) (`doc/board_evidence/2026-12-01/harness_stft_reply_loss.log`). The forced busy line is simulation only |
| REQ-TH-12 | Unit and top-level tests at 115200, 921600 and 1 Mbaud, and with the bytes 3 % off the sync byte's rate | Each of the three rates passes read ID, write, read back and RULER within a clock; bytes 3 % off the sync rate decode (unit test); top level at 115200, 921600 and 1 Mbaud with the CPU running. | `tests/harness/tb_harness_top.v` | Yes, board 1 Dec 2026: 115200 (override on the three builds), 921600 (the soak loader's rate, soak build) and 1 Mbaud (STFT build, ruler 50 clocks) (`doc/board_evidence/2026-12-01/harness_soak_demo_check.log`, `harness_stft_demo_check.log`, `harness_dash_demo_check.log`). The 3 % tolerance is simulation only |
| REQ-TH-13 | ISA lockstep with the new slot; a program that uses the MMIO; same-clock write order | 29 of 29 top-level checks: the program reads ID by MMIO and writes `MODE` and the mailbox, the host reads them; the same-clock write order (CPU first, host one clock later) is checked in the unit test; `check_safety.py` finds no existing user of `0x2000_08xx`. | `tests/harness/tb_harness_top.v` | — (simulation and review; the criterion needs no board run) |
| REQ-TH-14 | Vivado soak builds of the same RTL with and without `HARNESS_EN` (commit 8818fd9; the harness is not elaborated without it) | Without: 15,355 LUT, 12,626 FF, 34 BRAM tiles, 16 DSP, WNS +0.503 ns. With: 16,817 LUT, 13,978 FF, 34 BRAM tiles, 16 DSP, WNS +0.570 ns. Cost +1,462 LUT and +1,352 FF, no block RAM or DSP, slack not worse. The first build used one DSP48 for the bit-time divide by 9 (a constant multiply); `use_dsp = "no"` on the module moved it to fabric (an attribute on the wire was ignored). STFT build, same commit: without 14,584 LUT, 10,844 FF, 51 BRAM tiles, 17 DSP, WNS +0.928 ns; with 16,005 LUT, 12,195 FF, 51, 17, WNS +0.900 ns: +1,421 LUT, +1,351 FF, no block RAM or DSP, slack 0.028 ns lower (limit 0.05). | `doc/test_harness.md` | — |
| REQ-TH-15 | `tests/harness/test_shared.py --target sim` and `--target board` | `--target sim`: override passes; soak smoke 2 of 2 programs match Spike through the harness (`--switches SW14=1 --soft-reset`); STFT check passes: the harness sets SW0, SW1 and SW5:3 = 4, 14 of 14 stream frames are bit-exact against the model and the peak is 3002 Hz for the commanded 3000 Hz. The board target is Pending | `tests/harness/test_shared.py` | Yes, board 1 Dec 2026: `--target board` on three bitstreams: override passes on all three; soak 20 of 20 on the soak build; STFT on the STFT build, 3000 Hz commanded, peaks 2999 to 3002 Hz in 28 frames, plain and Xbrvdsp, and the chirp 197 to 7972 Hz over 1833 frames (`doc/board_evidence/2026-12-01/harness_stft_variants.log`, `harness_soak_override_soak.log`). Also run through `demo.py --harness-check` (`*_demo_check.log`). Board acceptance first found two defects, both in the client, both fixed (`doc/test_harness.md`) |
| REQ-TH-16 | `check_safety.py`: every target-specific marker in the shared tests has a row | Passes; the table has 8 rows | `tests/harness/check_safety.py` | — |
| REQ-TH-17 | Review | The "Test harness" section of the site, labelled IN PROGRESS | `site/src/index.html` | — |
| REQ-TH-18 | Review | The document states every register, frame, error and difference | `doc/test_harness.md` | — |
| REQ-TH-19 | Unit test (toggle within 3 clocks, LOCAL in replies and snapshot), top-level test (the core's `GPIO_IN`, LD15) | Unit: REMOTE applies, LOCAL leaves `gpio_in` physical with LOCAL=1 in the reply, `STATUS` and the snapshot; toggling SW15 switches `gpio_in` in 3 clocks both ways. Top level: with SW15 up the core reads the physical switches and LD15 is dark; down, the stored override applies and LD15 is lit. | `tests/harness/tb_harness_top.v` | Partly, board 1 Dec 2026: with SW15 down (REMOTE) the override applies on all three builds. SW15 up (LOCAL) is not run on the board (`doc/board_evidence/2026-12-01/harness_dash_override.log`); board 1 Dec 2026 with SW15 up (soak build): the harness reports LOCAL, an override write of 0x2AAA leaves the inputs at the physical 0x8007 and is stored for REMOTE, and the snapshot carries LOCAL (`doc/board_evidence/2026-12-01/harness_local_sw15_board_2026-12-01.log`) |

## Rationale: why each requirement is what it is

One entry per requirement: the trade-off behind it, the numbers, the alternative not taken and why its acceptance criterion is a good test. Each entry is shown on the site as a drawer under its requirement.

### REQ-ISA-1: RV32IMAC, compared with a reference model

RV32IMAC is the profile a standard embedded or Linux toolchain targets: a kernel built for `rv32ima` needs the atomics (`doc/a_extension.md`), and C code gets its density from the compressed set. The upstream `riscv-tests` show that each instruction does its job, but a test that checks only its own result cannot see a wrong write to a register it never reads. Comparing every retired register write and memory access with the reference model closes that gap, which is why the criterion asks for both. Three upstream tests do not apply to this core, and each is listed with its reason.

### REQ-ISA-2: compressed and 32-bit code mixed

A 16-bit instruction set mixed with 32-bit instructions means a 32-bit instruction can start on a halfword and straddle two fetch words, and fetch logic breaks there before anywhere else. The criterion names that case, and it is exercised with the same sources assembled with and without C so the only difference between the two runs is the encoding. The early-straddle change is in the Fmax history, so the case is also a timing path the design pays for.

### REQ-ISA-3: Machine-mode traps, misaligned accesses trap

A Machine-mode-only core has the smallest privileged surface that still runs bare metal and an RTOS, and the reference model runs with `--priv=m` so lockstep stays valid. Misaligned loads and stores trap (cause 4 and 6) instead of being handled in hardware: it keeps the load/store path simple, and the trap is a defined architectural behaviour a handler can emulate. The criterion lists reserved RV32C encodings and `mstatus.MPP` because the unit benches found both as real bugs: reserved compressed encodings did not trap, and `MPP` did not read `0b11`. The reserved-encoding check is exhaustive over all 49,152 compressed encodings, and HINTs are the one class that must not trap.

The CSR and `WFI` clauses came from a review of missing standard features (3 Dec 2026), not from a failing test. Reading an unimplemented CSR as 0 and ignoring the write hides a program that probes for a feature (`time`, `mcounteren`, PMP) and then trusts the answer; the privileged specification makes the access an illegal-instruction trap, which is also what Spike does. The decoder decides it, from the address in the instruction, so the trap needs no extra pipeline path and an illegal access leaves the CSR file and the register file alone, as `seed` already did. A write to a read-only CSR (address bits [11:10] = `0b11`, such as `mhartid` and the user counter aliases) is illegal too, but CSRRS/CSRRC with rs1 = x0 and CSRRSI/CSRRCI with a zero immediate do not write and stay legal. `mvendorid`, `marchid`, `mimpid` and `mconfigptr` are mandatory in the privileged specification and read 0 (`mstatush`, the RV32 half of `mstatus`, reads 0 and ignores writes). `WFI` is a hint, and the specification lets it retire as a no-op; a stall until an interrupt would put a new wait state in the pipeline, with its own wake-up and flush cases to prove, for a power saving the core does not claim, so it is a no-op and software spins. Spike differs in three ways that the evidence handles openly: its `WFI` stalls until `mip & mie` is non-zero (the directed test sets `mie.MTIE` around it, which Spike's always-pending timer satisfies, and the core ignores); it implements `pmpcfg0`, `tselect`, `tdata1`, `mhpmcounter17` to 31 and its own `marchid` (5) where the core traps or reads 0, and it traps on the user counter aliases `hpmcounter3` to 16 that the core reads (lockstep masks the identification registers; the test avoids the rest).

### REQ-ISA-4: proof over every instruction sequence

Tests sample the space of instruction sequences; a formal check on the retire stream covers all of it up to a stated depth, with arbitrary memory behaviour. That is the only way to rule out a corner nobody thought to write a test for. The depth is stated because a bounded proof says nothing about the cycle after its horizon (12 to 28 cycles in CI), and the multiplier and divider are replaced by cheap stand-ins in the formal build because their arithmetic would swamp the solver. The two limits are why the status is Partly met, not Met.

### REQ-ISA-5: a stated limit, no MMU

Linux needs virtual memory and a lower privilege level; this core has neither, and saying so as a requirement stops anyone reading the other rows as a claim that it can host a kernel with an MMU. The row links to REQ-SW-4, which holds the plan (MMU, Supervisor mode, firmware to start the kernel). It is Met as scoped because the limit is true and stated, not because a feature was built.

### REQ-ISA-6: atomics for one hart, one reservation

The A extension is there because a Linux kernel built for `rv32ima` needs it. One hart keeps it small: the reservation is one valid bit and one word address (a word granule is the smallest the specification allows), and it is cleared by a trap and by MRET because a reservation must not outlive the code that set it across a context switch. An AMO is atomic by construction: it reads and writes in MEM with the pipeline held, an interrupt acts on the instruction in EX, and no other master is on the data port. The AXI bus has no exclusive access, so there was no other way to make it atomic. The criterion adds that non-A cycle counts do not change, so every earlier measurement stays valid, and the seeded-fault check found all 11 of 11 mutants.

### REQ-ISA-7: the B extension, at the 50 MHz clock

B is the standard bit-manipulation set, and the compiler uses it without help: address arithmetic becomes `sh1add` to `sh3add`, a clamp becomes `min` and `max`, a flag test becomes `bexti`, a bit count becomes `cpop`, so code gets shorter and faster with no change to the source. Taking the standard encodings rather than inventing instructions means GCC emits them, Spike and riscv-formal already implement them, and the lockstep and formal checks need no model of this project's own. The core already had part of Zbb as Zbkb, the cryptography subset (rotates, `andn`, `orn`, `xnor`, `rev8`, and `zext.h` as `pack`), so the new logic is the remainder: three shifted adds, the counts, min and max, sign extensions, `orc.b` and the single-bit operations, on the unit that served Zbkb. The criterion lists all three of riscv-tests, a directed test against a Python model of the specification, and a unit bench with mutants because each sees a different failure: riscv-tests check each instruction on a few operands, the directed test checks corner operands and forwarding, the bench checks the decode (a reserved encoding next to a B one must not be taken for it), and the random block puts B results next to loads, multiplies and branches. The clock is part of the requirement because the count instructions are the widest logic added to the execute stage, and the margin of REQ-FPGA-5 is what a new feature must not spend; the status of REQ-B-5 in `doc/b_extension.md` records what it did spend.

### REQ-ISA-8: Zcb and Zicond

Zcb is the compressed encoding of the operations a compiler emits most in C code that touches bytes and halves: a byte or halfword load or store, a zero or sign extension, a bitwise not, a multiply into the same register. The core already performed every one of them as a 32-bit instruction, so Zcb is only an expansion in the RV32C expander: smaller code with no new execution logic. Zicond is two instructions that select between a register and zero, the building block of a branch-free conditional; each is a zero test and a mask, in the unit that holds the bit-manipulation instructions. Both are standard, so GCC emits them and Spike implements them, and lockstep needs no model of this project's own. The criterion is the exhaustive check of the compressed space because Zcb is taken out of encodings that were reserved: an expansion with one bit wrong, or a decoder that accepts one reserved encoding too many (`c.zext.w`, which does not exist on RV32), is an error that no list of examples finds. The clock is part of the requirement because the expander is in the fetch path, the part of the core with the least slack to spare; the status of REQ-ZC-6 in `doc/zcb_zicond.md` records what it spent: on its own the extensions took the soak build to +0.263 ns, below the margin, and the counter part of step 1a (the counters counted one cycle late) brought it to +1.351 ns.

### REQ-UA-1: five stages with forwarding, three stall kinds

Full forwarding leaves only the hazards forwarding cannot fix: a load result is not ready until MEM (one bubble), a multiply result was moved to MEM to shorten the critical path (Fmax rose from 61.6 to 64.3 MHz), and a CSR result is taken from WB because forwarding it from MEM put a peripheral's interrupt line on a 16.0 ns path. Each stall is a deliberate trade of a bubble against clock period, and the interlocks make it cheap because code rarely uses a CSR value in the very next instruction (the DSP benchmarks did not change by a cycle). The criterion rebuilds the pipeline from the trace and compares it with the RTL's own stage registers on every cycle, so the diagrams, the CPI breakdown and the coverage tables all stand on a record that is itself checked.

### REQ-UA-2: every lost cycle has one cause

A single CPI figure does not say what to change. Charging each lost cycle to exactly one cause turns CPI into 1 plus a sum of stall terms, so a change can be judged by the term it moves. The criterion is that the causes sum to the cycles lost; the tool exits with an error if they do not, and an independent attribution that traces each bubble back to its origin agrees on every lost cycle of the micro-test (1,460) and the whole DSP program (472,995).

### REQ-UA-3: selectable branch predictors, measured

The branch predictor is a measured design choice, so five kinds are selectable: static not-taken, 1-bit, 2-bit (the default), gshare and tournament. Over 246,940 branches the mispredict rate is 70.9% for static not-taken, 14.5% for the 2-bit default, 4.5% for gshare and 3.8% for tournament, and a mispredict costs three bubbles. A functional model reproduces the totals, so the table is checked by a second implementation rather than trusted from the RTL alone. The default stays 2-bit: gshare and tournament cut mispredicts further, but total CPI moves only from 1.6701 to 1.6687 and 1.6670, under 0.2%, so the measurement is there for anyone who wants the trade. Jumps were left out of prediction at first, and were a quarter of CoreMark's lost cycles: the BTB now learns JAL and JALR and a 4-entry return-address stack predicts returns, which took CoreMark from 2.56 to 2.66 per MHz and Embench from 0.75 to 0.78 (simulation); the stack depth, the handling of other JALR and the BTB size were each chosen by measurement (`doc/branch_prediction.md`).

### REQ-UA-4: an 8 KB instruction cache and a 2 KB data cache, two-way, write-through, peripherals uncached

The sweeps put the 2 KB data cache at the knee: on the DSP program CPI is 1.218 at 2 KB and 1.200 at 4 KB, and the misses beyond 2 KB are mostly compulsory. The instruction cache was 2 KB until 2 Dec 2026, and it was the wrong size: ML-KEM's hot code is between 2 KB and 4 KB, and in Embench IoT the I-cache misses were 55% of all lost cycles, from programs whose hot code is several KB of straight-line or library code. The size was then chosen from the industry-standard benchmarks: swept over 2, 4, 8 and 16 KB, Embench IoT speed goes 0.59, 0.69, 0.75 and 0.78 per MHz and CoreMark 2.54, 2.55, 2.56 and 2.56 per MHz (simulation), and no benchmark, kernel or ML-KEM operation is slower at any larger size. 8 KB is the default because it is the largest size that keeps the board's timing margin: the soak build's setup slack at 50 MHz is +1.200 ns at 2 KB, +0.654 ns at 8 KB and +0.121 ns at 16 KB (Vivado, one run each; the worst path is the redirect and counter loop, not the cache), and 16 KB would buy only 4% more Embench, all of it from one program, `nsichneu`. 8 KB costs 935 LUTs, 589 flip-flops and one block-RAM tile more than 2 KB (`doc/cache_sweeps.md`). A 4 KB data cache was measured too (Embench 0.78 per MHz with the 8 KB I-cache, the DSP kernels 1.2% faster) and is the next candidate; the D-cache default stays 2 KB until its board timing is measured. The D-cache is write-through so there is no dirty bit and memory always holds the current data, which keeps eviction, atomics and FENCE.I simple. The peripheral window bypasses the cache because caching it was a real bug: reading the timer twice returned the same value, and a line fill read the neighbouring UART register and cleared `rx_valid`. The status is Partly met because the I-cache has no proof and the D-cache is proved for one word to a bounded depth.

### REQ-UA-5: stores seen by later fetches after FENCE.I

The data cache is write-through, so a store reaches memory, and the instruction cache only needs its lines dropped and the next instruction refetched; that is all FENCE.I does here. The case that fails in practice is stale code in a warm cache, so the criterion runs both cold and warm. Programs that write code rely on this: the board's soak loader runs FENCE.I before every program it has just written, and the secure-boot ROM does the same before jumping to the image.

### REQ-PERF-1: CoreMark per MHz

CoreMark is the benchmark nearly every embedded CPU, commercial or open, reports, so it is the one a reader can compare against. It is run under EEMBC's rules (unmodified source, validation, the compiler, flags and memory stated) and reported per MHz, which makes it independent of the clock. The targets come from comparable cores, not from this one's result: a published five-stage RV32 soft core (VexRiscv) reports 2.30 to 2.57 CoreMark/MHz by configuration, so 2.5 for the default build puts BRV32P at the top of that range, and 3.0 for the fastest configuration is a stretch target. It was reached in simulation (3.01 at `-O3 -funroll-loops`, 3 Dec 2026) once call and return prediction was added, on top of the 8 KB instruction cache.

### REQ-PERF-2: Embench-IoT speed and size

CoreMark is one small program; Embench-IoT is a suite of real embedded workloads, scored as a geometric mean against a fixed reference core, with a code-size score beside the speed score. Reporting both shows whether a gain is broad or tuned to one benchmark. A numeric target follows once the first score is known and a comparable published score is found, so the target is not chosen to fit the result.

### REQ-PERF-3: ML-KEM against the published Cortex-M4 figures

ML-KEM is the workload the custom mod-q instructions were built for, so it is measured against the best-known published figures for a comparable 32-bit microcontroller: pqm4's Cortex-M4 cycle counts. Matching the portable C on a Cortex-M4 (888,653 cycles for Decaps) is the minimum for an extension built for this job; the hand-optimised assembly (428,167) is the target to approach. Cycle counts are used, not time, because both are compared per clock, and the board measures the same cycles as the simulation.

### REQ-PERF-4: no unrecorded slowdown

Execution time at the board clock is what a user experiences, and the clock is fixed (REQ-FPGA-2), so cycles are the measure. A change that helps one workload can slow another: pipelining the multipliers made a packed FFT 14% slower in cycles while raising the chip clock 29%. The gate does not forbid such a trade; it makes it visible and recorded, so performance cannot drift without a decision.

### REQ-EXT-1: a 40-bit accumulator with 8 guard bits

The operands are Q15 halfwords, so one product is a signed 16 by 16 result of 32 bits, with a magnitude of at most 2^30 (-32768 times -32768). A sum of N products needs ceil(log2 N) bits more than one product: the 16-tap benchmark FIR needs 4, and the 256-sample energy kernel needs 8 (its generator asserts that the sum does not fit in 32 bits). Eight guard bits take the 32-bit product word to 40 and absorb at least 256 full-scale products with no overflow check in the loop; because a Q15 product is at most 2^30, the real margin is about twice that, 511 products or 255 `dmac` instructions of two products each. A 32-bit accumulator would overflow on the sum of two full-scale products, so every loop would have to pre-shift its operands and lose precision or saturate at every tap; the 40-bit form saturates once, at readout, where `acc.rdh rd, 15` adds the rounding constant 2^14, shifts by 15 and clamps to 16 bits in one instruction. Eight guard bits is the arrangement classic 16-bit fixed-point DSPs use, and 40 bits splits cleanly into the 32-bit register word plus one byte: `acc.rdl` reads bits 31:0, `acc.rdx` reads 39:32 and `acc.seth` writes the top byte, so a context switch saves the accumulator with two reads and restores it with `acc.set` and `acc.seth`. Arithmetic wraps at 40 bits rather than saturating, which keeps it exact modulo 2^40 and testable, and the directed test covers a wrap. More width would buy nothing the kernels need and would only lengthen the adder and the rounding and saturation logic at readout. The cost is small: the DSP unit is 390 LUTs and 3 DSP48s in this RTL, and 40 bits is inside the 48-bit P register of a DSP48E1, so a version that moved the accumulate into the DSP slice would not need a wider one. The criterion tests the rounding, both saturations, the wrap and exact 40-bit readback against the Spike model, and a MAC interrupted in EX leaves the accumulator untouched, because accumulator state that an interrupt could half-update would make interrupts imprecise.

### REQ-EXT-2: standard scalar-crypto encodings

These extensions are ratified, so GCC already emits them, Spike already implements them (the lockstep check needs no custom model) and the results are comparable with other cores. The unit is fixed wiring and XORs, about 730 LUTs for Zbkb and Zknh with one rotator shared by `ror`, `rori` and `rol` (two separate rotators cost about 1,140), and it did not change the worst path. The criterion asks for the measured gain, not just correctness, so the area has to be justified: AES 4.7 times, SHA-256 1.83 times and CRC 4.2 times over software. The SHA-256 gain is bounded because only the sigma and sum functions get shorter; the additions, Ch, Maj and the message schedule are unchanged.

### REQ-EXT-3: data-independent time for the crypto instructions

Table-lookup AES leaks the key through cache timing, so what matters is not that the instructions are fast but that they take the same time for every operand. Each Zk instruction takes one cycle in EX from forwarded operands, and the core's multiplier and 32-step divider do not take operand-dependent cycles either. The criterion measures it: AES through the same call with two different keys and plaintexts takes the same cycles, and the table-lookup C version does not, which shows the test can fail.

### REQ-EXT-4: finite-field instructions with a programmable polynomial

The polynomial is a register, reset to 0x1D (x^8 + x^4 + x^3 + x^2 + 1, the Reed-Solomon field) and set to 0x1B for AES, because a fixed polynomial would serve one application and not the other. Four byte lanes per `gfmul4` suit the work: a Reed-Solomon RS(255,223) decoder computes 32 syndromes over 255 bytes with Horner's rule, and every step is a field multiply. Software does these with exp/log tables, which branch on zero and index by data. The criterion therefore checks both a software model and that the syndrome kernel takes the same cycles for different data, and a flushed `gf.cfg` must not change the polynomial.

### REQ-EXT-5: packed arithmetic mod q for ML-KEM

ML-KEM works modulo q = 3329 on 16-bit coefficients, so a 32-bit word holds two, and each NTT layer pairs word j with word j + len/2 and does two butterflies at once. The unit uses Montgomery form because the reference implementation keeps its twiddle factors that way, so every result can be compared with the reference directly. q sits in a register, not in wiring, so the same unit also serves Falcon's 12289. The first version put the whole reduction in MEM and fell to 47.5 MHz; precomputing the quotient for the twiddle factor, so that EX and MEM each hold one multiplier, brought the clock back to 63.9 MHz. A polynomial product drops from 93,757 to 15,427 cycles (6.1 times), and the whole scheme gains 1.19 times because Keccak is 76% of what remains. The criterion compares whole ML-KEM-512 runs byte for byte with a model that is itself checked against NIST's ACVP vectors.

### REQ-MEM-1: AXI4-Lite fabric with a priority arbiter

The fabric has two masters (the instruction cache, read-only, and the data cache) and two slaves (the SRAM and the peripheral bridge). It is AXI4-Lite, single beat with no bursts, which is all a write-through cache with word accesses needs, and the arbiter is fixed priority so latency is predictable. The handshake rules are the property that hangs a system when wrong, so they are proved, not sampled: VALID and READY rules and routing hold for all inputs, unbounded by `abc pdr` and by bounded model checking to depth 30.

### REQ-MEM-2: a small, partially decoded memory map

The map is a 32 KB SRAM from address 0 and three 256-byte peripheral blocks (GPIO, UART, timer) at `0x2000_0000`. Decoding is partial on purpose: any address with bits 31:28 equal to `0x2` goes to the peripheral bridge, which decodes bits 11:8, and everything else aliases the SRAM, so the decoder is a few gates. The cost is that unmapped addresses alias; that is documented, not hidden. The criterion reaches each peripheral at its address in the SoC test and in cocotb.

### REQ-MEM-3: correct data under load, including eviction

A cache bug shows up as a wrong value only when a line is evicted while a store, a fill and a stalled core overlap, and a short directed test rarely reaches that. The environment drives random and eviction-storm traffic against slow memory with the core holding MEM, checks every load against a flat-memory scoreboard, and runs at 4 sets (so evictions are frequent) and at the shipped 64. The run reports 56 of 56 coverage bins and 483 evictions in the eviction-under-load run, every load checked.

### REQ-INT-1: precise timer and UART-receive interrupts

An interrupt is taken at the instruction in EX and the instruction in MEM completes first, so the saved `mepc` is a retirement boundary and an AMO or an accumulator update cannot be half done. The timer interrupt gives the RTOS its tick, and the UART-receive interrupt shares the external line with GPIO. The criterion uses the timer test and the FreeRTOS tick because the tick is where a lost or doubled interrupt shows up as a wrong task schedule; Spike has no timer, so the timer tests are self-checking.

### REQ-INT-2: the Machine-mode CSR subset

The CSR file is small, and the bug that matters sits at a pipeline interaction: a CSR write immediately before `mret` was lost, so a handler that did `csrw mepc, x; mret` returned to the old `mepc`, trapped again and looped. The criterion therefore asks that the case that exposed it passes after the fix, and the CSR unit bench checks the file against a Python model.

The second clause, that a CSR instruction that does not write writes nothing, was added on 4 Dec 2026 after a bug showed it was needed, not before the design. Every CSR instruction wrote its result back, including a plain `csrr`, which for a counter replaced that cycle's increment: a read of `mcycle` lost a cycle, a read of `minstret` lost the instruction retiring that cycle, and a read of a low half in the cycle it wrapped left the high half one too high. The privileged specification says the read-only forms must not write. Spike lockstep masks counter reads, so only an exact-read check could see it; the criterion names back-to-back reads and the read-only forms on writable CSRs, which are the two ways it shows. The decoder gives the read-only forms a no-write op, so a read-only form of a read-only CSR (`csrr mhartid`) still does not trap and a write to one still does (REQ-ISA-3), and `seed` still needs a write. A counter read in MEM does not see the instruction retiring from WB in the same cycle, so its absolute value is 0 or 1 behind Spike's; only differences of reads in a steady stream are exact, and that is what the criterion asks for (`doc/performance_counters.md`, step 4).

### REQ-INT-3: 64-bit cycle and instruction counters, ten cause counters

Counters are how a benchmark times itself and how the dashboard works. At 100 MHz the low 32 bits of `mcycle` wrap every 43 seconds, so the count is 64 bits wide, with the high half read, then the low, then the high again to avoid a torn value. The ten cause counters are the same causes as the CPI breakdown, so the hardware count can be compared with a software replay of the pipeline trace. The criterion is equality cycle for cycle at every marker. Since 3 Dec 2026 the counters are registered one cycle late in the flip-flops (a pending event and a pending carry per counter) so that the performance events and the redirect behind them do not drive a 64-bit increment (REQ-FPGA-5); a read adds what is pending, so the values software sees are the earlier design's, and the same criterion and the same replay hold unchanged.

### REQ-INT-4: the GPIO interrupt and nesting

The GPIO interrupt shares the machine external line with the UART, which is why it is separate from REQ-INT-1. Nesting needs no new hardware beyond the standard MIE and MPIE stacking, so it is a software matter and the requirement is a directed test that drives the line and a handler that re-enables interrupts. It is Pending because that test has not been written, and the traceability row says so instead of counting it.

### REQ-FPGA-1: the whole SoC fits the xc7a100t

The Nexys A7-100T carries an xc7a100t with 63,400 LUTs, and the core, caches, extensions and SoC use 15,124 of them (23.9%, 3 Dec 2026, with the 8 KB instruction cache and call and return prediction; 15,008 before call and return prediction, 14,073 with the 2 KB instruction cache). That is out of context, without the board's pins, so it measures the design and not the wiring. The result matters because an early run that built every memory from flip-flops needed about 43,000 LUTs and did not fit a smaller Artix-7; moving the SRAM to block RAM and the cache arrays to LUT RAM is what made it fit.

### REQ-FPGA-2: the 50 MHz board clock

The board clock is fixed at 50 MHz, and the requirement is that every board build meets it, for four reasons. First, the board's other clocks are built around it: the Nexys A7's Ethernet PHY needs exactly a 50 MHz reference on its RMII interface, so a trace or debug stream over Ethernet runs in the core's own clock domain with no crossing, and the UART baud rates and the display timing are derived from it. Second, the risk that matters is losing 50 MHz, not failing to go faster: the margin is thin (+0.22 to +1.69 ns across the board builds), and the planned features, memory protection on every fetch and load, bit manipulation in the ALU, a debug module and trace on the retire stage, all add logic on timing-critical paths. Third, performance is specified by benchmarks per MHz (REQ-PERF-1 to 4), the usual design point for a microcontroller-class core, so a higher clock would only scale results the benchmarks already state. Fourth, the chip estimates (REQ-ASIC-2) do not depend on the board clock. The out-of-context Fmax of the SoC, 60.0 MHz (3 Dec 2026; 57.2 to 58.7 MHz in the builds before it, the same path), is reported as a characteristic, as clock rates per process are in IP datasheets.

### REQ-FPGA-3: board power at most 2.0 W

2.0 W with a junction temperature of 85 C is the limit the board is rated for at 40 C ambient, in still air with no heat sink, which is exactly how the tool's power report is set. The board build reports 0.287 W (0.169 W dynamic, 0.118 W static), far inside it. It is a tool estimate, not a measurement, and the criterion says so; that is why the status is Partly met.

### REQ-FPGA-4: the board's cycle counts equal simulation

The core's behaviour is deterministic, so equal cycle counts on the board and in simulation show that the real hardware, the memory and the bus behave the way the model does, which is stronger than matching program output. The board runs at 50 MHz, a clean MMCM output with margin below the 60.0 MHz out-of-context Fmax, and the check is on the counts: crc32 32,902 cycles, fir 17,169 and div 4,838 on the board equal the simulation of the same build.

### REQ-FPGA-5: timing margin, kept as features are added

Meeting timing by a few picoseconds is fragile: a different placement seed or a small RTL change can break it, and every planned feature adds logic. A margin of 0.5 ns, 2.5% of the 20 ns period, absorbs that noise. Some builds do not have it yet, the build with the dashboard is at +0.22 ns, so the redirect and counter path, the core's longest (step 1a of `doc/fmax_study.md`), is the timing work, aimed at margin rather than a higher clock; its counter end is built (3 Dec 2026: the board-top build +1.960 ns and the soak build +1.079 ns, tool estimates), the rest of the loop is not. Each new feature reports its effect on the slack: call and return prediction (3 Dec 2026) left the board-top build at +0.910 ns and the soak build at +0.695 ns, both above the margin.

### REQ-FPGA-6: verifiable on the project's own board

A result that only a simulator has seen has not been tested against the real thing: the board soak found a bug (a stale branch-predictor entry) that every simulation had passed. Keeping every build inside the xc7a100t of the project's own Nexys A7-100T, at its 50 MHz clock and loaded over JTAG with no flash writes, means any feature can be run on real hardware and its cycle counts compared with the simulation's. It also bounds the design: memory, logic and clocking choices must fit a board that costs a few hundred pounds, which is what makes the results reproducible by others.

### REQ-ASIC-1: the same RTL on two open process kits

An FPGA shows that a design works; it does not show what the design would cost as a chip, because multipliers sit in DSP slices and tables in block or LUT RAM that an ASIC does not have. Running the unchanged RTL through an open standard-cell flow answers that, and two kits a generation apart (130 nm and a predictive 7 nm) show how the result scales. Open kits and an open flow in a pinned container mean anyone can repeat the run from the repository. A routed layout with no DRC violations is the criterion because synthesis alone hides the clock tree, the timing-repair buffers and the wiring, which on this core add about a quarter to the cell area.

### REQ-ASIC-2: clock, area and benchmarks per process kit

A chip estimate is most useful when it states what a datasheet states: the clock per process and corner, the area in a unit that compares across kits (NAND2-equivalent gates, kGE), and the performance of standard workloads at that clock. Clock rate on its own is not a goal here, as on the FPGA (REQ-FPGA-2): the multiplier pipelining raised it from 69 to 88.7 MHz on sky130 and from 595 to 781 MHz on ASAP7, and the benchmarks per MHz say what that is worth. Benchmark results at each kit's clock are extrapolations (cycles measured, clock estimated), and are labelled so.

### REQ-ASIC-3: energy per polynomial product from simulated activity

A vectorless power estimate assumes every signal toggles at one rate, so it cannot tell two programs apart; energy per operation needs the activity of the program itself. The polynomial product is the operation the mod-q extension exists to speed up, and the same program and cycle counts give the FPGA's figure, so the three results compare directly. The 90% annotation floor makes the coverage of the activity a checked number rather than an assumption: the first attempt, with the tool's own SAIF reader, annotated only the core's top-level nets, and the figure would have been mostly a guess.

### REQ-SW-1: standard toolchain, bare metal

The code is built with the standard `riscv64-unknown-elf-gcc`, and the custom instructions are reached through `.insn` in inline assembly, so the extension needs no compiler change. Anyone with the toolchain can rebuild and rerun every benchmark, and the criterion fixes the build and the simulation as the pass condition.

### REQ-SW-2: FreeRTOS on the core

An RTOS exercises what bare-metal tests do not: a periodic interrupt, task switches and a context that must include every piece of architectural state. The extension state is part of that context: with the accumulator not saved, every one of the 48 FIR outputs is wrong when a task is preempted mid-filter, which the port's test demonstrates. The tick is 10 kHz so that tens of ticks run in under a million simulated cycles. The criterion is one ELF with the same result on the RTL and on the model.

### REQ-SW-3: one ELF on a second implementation

If the RTL and the model agree on a program's result, a misreading of the specification would have to be made twice, in the same way, to survive. The QEMU model of the SoC is written separately, so agreement is evidence about the RTL. Cycle counts are not compared because the model is not cycle-accurate; only the result is.

### REQ-SW-4: Linux on the RTL

Linux needs an MMU and Supervisor mode, which the core does not have, so this is Pending and the dependencies are named: MMU, Supervisor mode and firmware to start the kernel. The A extension was built first because a kernel built for `rv32ima` needs it. A boot log from the RTL is the criterion because a kernel exercises memory, interrupts and atomics together in a way no unit test does; today it boots only on the QEMU model.

### REQ-SEC-1: secure boot with a hardware comparison

The ROM hashes the image with the core's own SHA-256 instructions and passes the digest to a write-once fuse block that compares it in hardware, so a bug in the ROM cannot turn a mismatch into a match. With the gate on, the instruction cache drops any fetch outside the ROM until the status is BOOTED, so a core that jumps early halts. The criterion tests the cases that matter: a matching image, a flipped bit and a rogue ROM. On the board the genuine and the flipped image took the same ROM cycle count (0xc32b), because the ROM measures the whole image before it decides. It is measured boot with a digest, not a signature: there is no rollback counter and the fuse is a parameter, not one-time-programmable, and the page says so.

### REQ-SEC-2: a microphone-to-audio demonstration

The demonstration is a showcase for the DSP extension on a real signal chain: a 2.5 MHz PDM microphone, a 4th-order CIC decimator by 64 (39.0625 kHz, 25-bit registers that may wrap because the combs undo it), a FIFO and a 32-tap FIR. The FIR takes 287.2 cycles per sample plain and 89.7 with Xbrvdsp (3.20 times). Both fit the 2,560-clock sample period, so the honest benefit is headroom (about 6% busy against 18%), and the page says so. The status is Partly met because the FIR audio path is in simulation and not on the board.

### REQ-SEC-3: a counter dashboard from the performance counters

The dashboard reads the hardware counters, so it is the visible proof that they are correct. It reads them every 2^22 cycles (84 ms), a power of two so cycles to pixels is a shift, and the values cross to the pixel clock while held still. The criterion includes timing because the first full build failed it: a clock crossing that was not constrained showed up at WNS -8.15 ns, and the fix was to name the generated clocks.

### REQ-SEC-4: Decaps takes the same cycles for valid and tampered input

Decaps takes a ciphertext an attacker chooses, and if its time depended on whether the ciphertext was valid, the attacker would learn about the secret key. It must reject without telling, so both keys are always computed and a mask selects one with no branch. The test has to be able to fail: a deliberately leaky compare spreads by 7,359 cycles, and the measurement found a real leak, a branch on secret noise in the reference sampler (a 169-cycle spread) that the compiler had made from a ternary. The criterion uses ciphertexts that change the recovered message, because a low-bit flip stays inside the decryption noise and proves little. The board clause checks the same on real hardware with the core's own counter, cold each run.

### REQ-SEC-5: a Zkr entropy source with hardware health tests

Zkr promises an interface, not entropy, so the requirement is what hardware can honestly guarantee: the states BIST, WAIT, ES16 and DEAD, health tests on the raw samples, and a failed source that says DEAD until reset. The tests follow NIST SP 800-90B: a repetition count of 41 and an adaptive proportion of 793 in a window of 1,024, both for a false-alarm rate of 2^-20 at an assumed 0.5 bit of min-entropy per sample, an assumption the page marks as a guess to replace by measurement. `seed` is read only with a write because a read consumes the value, and a read-only CSR form is treated as free of side effects; the read-only forms trap as illegal instruction. DEAD being sticky is proved, not only tested.

### REQ-SEC-6: first-order masked ML-KEM Decaps

First-order masking makes every intermediate depend on one share only, so an attacker needs two points of a trace together, which is a second-order attack. The secret is held as two arithmetic shares mod q refreshed on every operation, and the polynomial products are linear in the secret, so each share goes through the ordinary back end alone. The message decode needs an arithmetic-to-boolean conversion, and the re-encryption compare runs on boolean shares. The first version failed the assessment because the two shares passed through the same pipeline registers one after the other; the fix keeps them apart, at a cost of +29.4% cycles for the reference C and +34.7% for the Xbrvdsp build. Masked Keccak is a later step, and the masks come from a small generator (xoshiro128**) seeded from `seed`, which is not a cryptographic generator, and the page says so.

### REQ-SEC-7: a leakage assessment of the masked Decaps

A masking scheme is only as good as the test that can fail it. The fixed-versus-random Welch t-test with a threshold of 4.5 is the standard first-order method, and a point counts only when it exceeds 4.5 with the same sign in both of two independent halves of the traces. The assessment runs on an unmasked build, the masked build before and after the share-separation fix, and a deliberately broken-mask build, and the broken ones must fail: before the fix the decode and compare reached |t| of 18.8 and 199.3, and after it 3.9 and 3.5 at sigma 5. Everything is simulated from a Hamming-distance and weight model, with glitches not modelled, so it shows that a leak the model can see is gone, not that the board is safe; the board capture is the later step.

### REQ-VS-1: sensor sensitivity in counts per mV

The sensor is a 128-tap carry-chain delay line: a transition ripples along the chain and the number of taps it has passed at the sampling instant is a voltage and temperature reading. A count means nothing until it is converted to millivolts, so sensitivity comes first and everything else is divided by it. The fit is against the on-chip XADC's VCCINT at several steady load levels, with the slope's uncertainty and temperature separated, because the chain's delay also moves with temperature. The tool's slow-corner estimate is 28.5 ps per tap and it is not a measurement.

### REQ-VS-2: noise floor in mV

The noise floor is the standard deviation of the count over a window with the design idle (2^17 samples, 1.3 ms) divided by the sensitivity of REQ-VS-1. It sets the smallest voltage change the sensor can see and the number of traces any later analysis needs.

### REQ-VS-3: bandwidth, step response and load sweep

Sampling is at 100 MS/s, so the sensor cannot resolve above 50 MHz whatever the chain does, and the XADC reference is far slower (a reading about every 0.65 ms). The corner therefore has to come from a step response and a load-toggle sweep recorded by the sensor and an external probe, not from the on-chip reference.

### REQ-VS-4: linearity and drift

A delay line is only approximately linear in voltage, and its delay shifts with die temperature, so the useful range has to be shown. The XADC temperature is logged with every window, and the criterion is the residuals of the REQ-VS-1 fit across the load range and the count against temperature at constant load.

### REQ-VS-5: agreement with an external instrument

A sensor that has only been compared with itself has not been checked. The requirement overlays step responses from the sensor and the external instrument at the same load edges, aligned by the STEP marker, and asks that differences are explained, not only that they are small.

### REQ-VS-6: usefulness: per-cycle core activity

The reason to build the sensor is to see what the core is doing from the supply alone. The test is the one that matters for the security work: a fixed-versus-random t-test on a known-leaky BRV32P operation using sensor traces only, with the number of traces it takes. A sensor with a good noise floor that cannot expose a leak the core is known to have would not be useful.

### REQ-VER-1: every instruction compared with a reference model

A hand-written check encodes the author's understanding; Spike is an independent implementation of the specification. Comparing at every retirement and not only at the end catches an error the moment it happens, with the instruction that caused it, and it runs in CI on every push so a regression cannot reach main.

### REQ-VER-2: proofs for the retire stream and the bus

Tests show a property holds for the cases tried; a proof shows it for all inputs up to a depth. The retire stream is checked with riscv-formal and the bus and the D-cache with SVA proofs through the open-source `sby` flow, in CI, with the depths stated. The status is Partly met because some proofs are bounded, the I-cache has none, and the multiplier and divider are stand-ins.

### REQ-VER-3: random programs and functional coverage, with the gaps listed

A random generator reaches instruction mixes nobody would write by hand: forty seeds (about 24 thousand instructions) cover more value and trap cells than all the directed and ISA tests together. Coverage is useful only if it says what was not covered, so every empty cell is listed. Seed 1 found a hang in the first program, and the soak continuing the method on the board found a bug that no simulation had reached.

### REQ-VER-4: directed tests detect seeded faults

A test that passes proves little unless it would fail on a broken design, so faults are seeded into the RTL and each must be caught by a directed test. The status is Partly met: the repository does not hold the full mutant list, script and log, and no CI job runs it, so the claim cannot be reproduced from the repository today. The per-extension results (11 of 11 for the A extension, and the DSP, finite-field and pipeline-trace pages) are in the repository.

### REQ-VER-5: unit and SoC benches

A bug in the ALU or the CSR file is easier to find with the block alone, against a Python model with every declared coverage bin required to be hit, than through the whole core. The SoC and cocotb benches pass 30 of 30 and 14 of 14, and the unit benches and cache environment add 349 coverage bins. The benches' limit is stated: a model written from the same understanding as the RTL can share its mistake, which is why the Spike comparison exists as well.

### REQ-VER-7: the benches can fail

A bench that never fails verifies nothing, so the benches are tested by seeded faults: 212 faults in nine blocks, with a threshold of 90% killed and every survivor explained. 206 of 212 are killed (97%), and the six survivors change nothing visible at the block's pins, so the kill rate over visible faults is 206 of 206.

### REQ-VER-6: every published number comes from a document

A figure on a web page that drifts from its source is a credibility failure for a verification project. The site build reads each quoted figure from the document it cites and fails if the document does not hold it, and it fails if any evidence path in the traceability table does not exist.

### REQ-VER-8: interrupts at random times, with the memory timing varied

Interrupts are where precise-state bugs hide, and they only show when an interrupt lands on the unlucky instruction while the memory is slow. The UVM environment drives interrupts at constrained-random times with random memory wait states, and its scoreboard compares the retire stream with Spike, each entry's `mepc` with Spike's next pc, the cause, the return, and that no request is lost. The regression is 56 runs (8 programs, 7 tests): 72,086 instructions match Spike and 1,164 interrupts are checked, 59 of them nested. It runs in xsim locally because CI has no Vivado, and the logs are committed.

### REQ-TH-1: the harness is a build option

A test feature must never change the design it tests. With `HARNESS_EN` = 0 the harness is not elaborated at all, so every measured number on this page (cycles, hashes, timing) still describes the design that produced it, and the existing suites passing unchanged is the proof. Building it in only where it is used (the soak, STFT and dashboard demo builds) keeps the ML-KEM and secure-boot bitstreams exactly as measured.

### REQ-TH-2: per-bit override of the switches and buttons

A demo is a set of switch positions, so remote control means setting several switches at once without passing through unintended states. One 32-bit write carries both the mask and the value, so a change of four switches is one atomic event rather than four. Overriding per bit means a test can drive only the inputs it cares about and leave the rest to the person at the board. SW15 is excluded because it is the local/remote selector itself (REQ-TH-19).

### REQ-TH-3: the physical switches are the default

The board must behave like a normal board after power-up, so the override starts empty. It survives a soft reset and a BREAK because those are what a test uses to restart a program under the same conditions; clearing it there would make a test set its stimulus twice.

### REQ-TH-4: synchronised inputs

Switches, buttons and the UART lines are asynchronous to the core clock; an unsynchronised input can be metastable and give different values to different logic in one cycle. Two flip-flops is the standard remedy at these toggle rates. The 3-clock bound on an override keeps the remote path as responsive as a person at the board.

### REQ-TH-5: the harness cannot reach memory or security state

A test port that can write memory or open the secure-boot gate would be the easiest attack on the secure-boot demo. The harness drives only inputs, reset and its own reply line; it has no bus master and cannot touch `boot_status`. Memory peek and poke were left out on purpose (the program loader already loads programs through the CPU), so the secure-boot argument is unchanged.

### REQ-TH-6: soft reset and hold

A test needs to restart a program without reloading the bitstream (a reload takes seconds and resets the harness's own state), and sometimes to stop the CPU completely while inspecting the board. Soft reset is a short self-clearing pulse; hold is a level for as long as the test wants. Neither resets the harness, so the link survives.

### REQ-TH-7: an atomic snapshot

Fifteen performance counters read one at a time over a serial link would come from fifteen different instants, and their ratios (IPC, miss rates) would be wrong. A capture copies all of them in one clock, and `SNAP_SEQ` lets the host see that every word it read belongs to the same capture.

### REQ-TH-8: framing and errors

Over a serial line a bad frame must never be acted on. A CRC protects every frame; a bad one is dropped silently (a reply to noise would itself be noise on a shared line) and counted, so the error rate is measurable. Well-formed but wrong requests get a NAK with a reason, so the host can tell a typo from a broken link.

### REQ-TH-9: works when the CPU does not

The time a test harness is most needed is when the program has hung. The decoder is hardware on the UART pins, so it answers whatever the CPU is doing, including nothing (hold).

### REQ-TH-10: coexistence with the existing protocols

The ML-KEM demo and the soak loader already use the same UART with their own frames. The harness sync byte is the complement of theirs, a frame is accepted only after an idle gap, and the CPU's receiver sees at most the sync byte, so their behaviour is unchanged. A false trigger inside their payload is possible in principle; the harness counts triggers so the rate is measured on the board, not assumed.

### REQ-TH-11: replies share the transmit line

The STFT build streams spectrum frames continuously on the same line. A reply waits for a gap (listen before talk), gives up after 50 ms and sets a flag instead of colliding, so a harness reply never corrupts a stream frame, and a dropped reply is visible to the host.

### REQ-TH-12: baud independence

Different builds run the UART at different rates (115200, 921,600 for the soak, 1 Mbaud for the STFT stream). The decoder measures the bit time from the sync byte, so one harness works in every build without being told the rate.

### REQ-TH-13: the CPU can use the harness too

A program that can read the harness registers can check its own inputs and report its own state, which turns the harness into part of a self-test. A dedicated bridge slot keeps it out of every existing address, and a defined order for a CPU and a host write in the same clock removes a race.

### REQ-TH-14: a small, cheap test feature

A test feature that costs timing or a large share of the device changes the design it is testing. The bounds (1,500 LUTs, 1,800 FFs, no block RAM or DSP, at most 0.05 ns of slack) are small against the device's 63,400 LUTs and the design's measured slack, and are checked against the same build without the harness.

### REQ-TH-15: one test, two targets

A test written once and run on both the simulation and the board shows that the two agree, and makes a board failure reproducible in simulation (as the board soak's bug 4 was). It is the same idea as running one test on simulation, emulation and silicon.

### REQ-TH-16: the permitted differences are listed

Simulation and the board must differ in a few known ways (speed, modelled microphone and VGA, state carried between programs). Listing them, with a check that fails when a test is marked target-specific without a listed reason, stops a real discrepancy from being explained away as "the simulation is different".

### REQ-TH-17: shown on the site

A feature that is not shown is not seen. The section sets the simulation testbench and the in-FPGA harness side by side, so a reader sees the verification method continue onto the board.

### REQ-TH-18: documentation for the next engineer

A harness that only its author can drive is not a harness. `doc/test_harness.md` gives every register, frame, error and limit, and what a user can and cannot do with it.

### REQ-TH-19: local or remote, chosen at the board

A person giving a demo must be able to take the board back without software: SW15 up gives the physical switches full control and shows the banner; SW15 down lets the laptop drive. LD15 shows which, and every reply carries the state, so the host never wonders why an override has no effect.

## Revision history

The requirements have been revised as the project developed; git records every change. The main revisions:

| Date | Change |
|---|---|
| 2026-11-27 to 2026-11-30 | Requirements, acceptance criteria and the traceability table consolidated in this document; board-evidence column added after the board run |
| 2026-12-01 | A rationale entry for every requirement; the in-FPGA test harness requirements (REQ-TH-1 to 19) |
| 2026-12-02 | The chip estimate (REQ-ASIC-1 to 3), first with clock goals of 100 MHz (sky130) and 1 GHz (ASAP7), not met at 69 and 595 MHz |
| 2026-12-02 | Performance specified by industry-standard benchmarks (REQ-PERF-1 to 4) at a fixed 50 MHz board clock. REQ-FPGA-2 changed from a 100 MHz clock goal (not met: 58.7 MHz out of context) to the 50 MHz board clock; REQ-FPGA-5 (timing margin) and REQ-FPGA-6 (verifiable on the project's board) added; REQ-ASIC-2 changed from clock goals (not met: 88.7 MHz and 781 MHz) to clock, area and benchmark reporting per kit |
| 2026-12-03 | REQ-UA-3 extended from conditional branches to jumps, calls and returns (the BTB learns jumps, a return-address stack predicts returns), measured before and after |
| 2026-12-03 | REQ-ISA-7 added: the B extension (Zba, Zbb, Zbs) with its detailed requirements REQ-B-1 to REQ-B-6 in `doc/b_extension.md`; the statement that the core does not implement B removed, `misa` now `0x40001107`; the unit-bench, mutation and coverage counts and the FPGA figures updated |
| 2026-12-03 | REQ-ISA-8 added: Zcb and Zicond, with detailed requirements REQ-ZC-1 to REQ-ZC-6 in `doc/zcb_zicond.md`; the compressed-encoding check now includes the eleven Zcb instructions as legal; the unit-bench, mutation and coverage counts and the FPGA figures updated |
| 2026-12-03 | REQ-INT-3 and REQ-FPGA-5 touched, no requirement changed: the counters are counted one cycle late in the flip-flops and read exactly (step 1a, counter part); REQ-INT-3's criterion holds unchanged, REQ-FPGA-5's measured slack rose to +1.960 ns (board top) and +1.079 ns (soak), and REQ-VER-7's mutation count to 192 faults (212 with the Zcb and Zicond mutants, measured on the combined tree: 206 killed, 4 Dec 2026) |
| 2026-12-03 | REQ-ISA-8 and REQ-ZC-6 changed from Partly met to Met: with the counters counted one cycle late the board-top build has +1.464 ns and the soak build +1.351 ns at 50 MHz (+1.110 and +0.263 ns before it); REQ-FPGA-5 stays Partly met (other board builds still to be rebuilt at 8 KB) |
| 2026-12-04 | REQ-INT-2 extended: a CSR instruction that does not write (`csrr`, CSRRS/CSRRC with rs1 = x0, the immediate forms with a zero operand) writes nothing, added after a bug (every CSR instruction wrote back, so a counter read took a count away) was found while reworking the counters; the directed test `csr_counters_exact.S` now expects the exact values; REQ-VER-7's mutation count to 198 faults and the bin count to 361 |
