# BRV32P specification: requirements, reconstructed after the build

**Read this first.** These requirements were written after the core was built. They were reconstructed to match
the design as it stands, and are the reference the verification is read against. They were not the starting
brief, and the page that shows them does not present them as one. Where the design falls short of a requirement
the status says so (the clock goal is the clearest case). The stages that were still to come when the
requirements were written, Linux and the board run, were specified before they were built, and were marked
**Pending**. The board run has since been made (30 Nov to 1 Dec 2026) and REQ-FPGA-4 is now **Met** on that evidence; Linux is
still Pending. Where a result was added after the requirement was written, the requirement says so.

Status words: **Met** (a measurement or proof in this repository backs it), **Partly met** (met in part, or
checked to a bound, the gap is stated), **Not met** (the design does not meet it today), **Pending** (specified,
not built or not run).

How each requirement is checked, and the evidence, is in the traceability table at the end, which has a **Board** column: what
ran on the real board for that requirement, with the document and log that show it, or a dash if nothing did (the logs are in
[board_evidence/](board_evidence/README.md)). What the checks
prove and do not prove is in [verification/README.md](verification/README.md).

## ISA and compliance

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-ISA-1 | The core implements RV32IMAC. | Every applicable riscv-tests `rv32ui`, `rv32um`, `rv32ua` and `rv32uc` test passes, and every retired instruction's register write and memory access equals the reference model's. | Met |
| REQ-ISA-2 | Mixed 16-bit and 32-bit code runs correctly. | The same sources assembled with C pass, including 32-bit instructions that straddle words. | Met |
| REQ-ISA-3 | Traps follow the privileged architecture for a Machine-mode-only core; misaligned accesses trap. | Misaligned loads and stores raise cause 4 and 6 with the right `mepc` and `mtval`; ECALL and illegal instructions trap and return with `mret`; every reserved RV32C encoding raises illegal instruction (HINTs do not); `mstatus.MPP` reads `0b11` (the only mode). | Met |
| REQ-ISA-4 | The retire stream obeys the RISC-V specification for every instruction sequence. | riscv-formal checks on the retire stream pass for all inputs up to a stated depth. | Partly met |
| REQ-ISA-5 | No virtual memory or lower privilege levels in this release. | Stated as a limit; any program that needs an MMU is out of scope until REQ-SW-4. | Met (as scoped) |
| REQ-ISA-6 | The A extension for one hart: LR.W, SC.W and the nine AMO*.W, aq/rl accepted; one word reservation, set by LR and cleared by SC, traps and MRET; misaligned LR raises cause 4, misaligned SC/AMO cause 6. Derived from what the Linux boot needs and written before the A extension was built ([a_extension.md](a_extension.md)). | `rv32ua-p-*` plain and with C in Spike lockstep; the `amo_*` directed tests; riscv-formal specs of LR and the nine AMOs; an AMO block in the random streams; non-A cycle counts unchanged. | Met |

## Micro-architecture and performance

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-UA-1 | A 5-stage in-order pipeline with full forwarding, and stalls for load-use, mul-use and csr-use. | The pipeline reconstructed from the trace matches the RTL's stage registers on every cycle of every ISA and directed test. | Met |
| REQ-UA-2 | Every cycle beyond one per instruction is attributed to one cause. | The ten cause counts sum to the cycles lost, for each benchmark in the CPI table. | Met |
| REQ-UA-3 | Branch prediction is selectable and measured. | Each predictor kind reports its mispredict rate on the benchmark branch stream, and a functional model reproduces the totals. | Met |
| REQ-UA-4 | Two-way, 2 KB instruction and data caches; the data cache is write-through; the peripheral window is uncached. | A write then read through the data cache returns what a flat memory holds; a peripheral access never hits the cache. | Partly met |
| REQ-UA-5 | A code write is seen by later fetches after FENCE.I. | Directed tests with FENCE.I on cold and on warm cached code pass. | Met |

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
| REQ-INT-2 | The Machine-mode CSR subset is correct, including a CSR write before `mret`. | The directed CSR tests pass; the case that exposed a bug passes after the fix. | Met |
| REQ-INT-3 | 64-bit `mcycle` and `minstret` with user aliases, and ten hardware cause counters. | The core's counters equal a software replay of the trace cycle for cycle at every marker. | Met |
| REQ-INT-4 | The GPIO interrupt and nested interrupts are handled. | A test drives the GPIO interrupt; nesting is a software matter. | Pending |

## FPGA implementation

| ID | Requirement | Acceptance criterion | Status |
|---|---|---|---|
| REQ-FPGA-1 | The whole SoC implements on the Artix-7 xc7a100t of the Nexys A7-100T. | Out-of-context place and route completes with the resource use reported. | Met |
| REQ-FPGA-2 | Fmax goal: the 100 MHz constraint is met. | Worst negative slack is zero or better at a 10 ns constraint. | Not met |
| REQ-FPGA-3 | Board power is at most 2.0 W. | The tool's power report for the board build is under the limit; the board measurement is separate. | Partly met |
| REQ-FPGA-4 | On the board, the core runs a program and its cycle counts equal simulation. | A board run reports counts equal to the simulated counts. | Met |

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
| REQ-ISA-3 | Directed misaligned and trap tests, Spike lockstep (Spike run with `--priv=m`); `tests/directed/mstatus_mpp.S` and `tests/directed/rvc_reserved.S`; all 49,152 compressed encodings against the RV32C tables (`tests/rvc_reserved/run_rvc_reserved.sh`) | Pass | `tests/directed/misaligned.S` | Soak, the CSR-and-traps configuration (its trap blocks), about 54,000 programs, 0 mismatches (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-ISA-4 | riscv-formal, CI subset | 76 of 76 checks pass to depth 12 to 28; the full-depth run was not made; multiply and divide are stand-ins | `doc/verification/01-formal.md` | — |
| REQ-ISA-5 | Not a checked property; a stated limit | No virtual memory in the RTL | `README.md` | — |
| REQ-ISA-6 | riscv-tests rv32ua and six `amo_*` directed tests in lockstep (two self-checking: Spike keeps a reservation across a trap and has no peripherals); riscv-formal LR and AMO specs; random AMO streams | 146/146 ISA tests; 300/300 random AMO seeds in lockstep; formal fast subset 86/86; 11/11 seeded faults caught; SC.W has no formal spec; Fmax not measured with the change | `doc/a_extension.md` | Soak, the A-extension configuration, about 54,000 programs: 12 mismatches, all explained as Spike dropping a reservation at its 5,000-instruction quantum, not the core; the other seven configurations 0 (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-UA-1 | Pipeline-trace check | Rebuilt pipeline matches the RTL every cycle on every test; it checks against the RTL's own rules, not a specification | `scripts/pipeview.py` | — |
| REQ-UA-2 | CPI breakdown by cause | Causes account for the lost cycles in each benchmark | `doc/cpi_breakdown.md` | The soak reads the ten cause counters on the board for every program and sums them (the coverage lines of `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`); not compared with a model there |
| REQ-UA-3 | Predictor sweep and a functional model | All five kinds measured; the page re-checks the totals | `doc/branch_prediction.md` | — |
| REQ-UA-4 | Cache sweeps, a D-cache proof, directed peripheral test | Sweeps measured; D-cache proved for one word to a bounded depth and checked under load by the pyuvm environment; the I-cache has no proof | `doc/cache_sweeps.md` | Both caches are exercised by the soak (miss-cycle counters in `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`); no separate board check |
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
| REQ-INT-2 | Directed CSR tests; the bug found by this check is shown on the site | Pass after the fix | `tests/directed/csrw_mret.S` | Soak, the CSR-and-traps configuration (`doc/board_soak.md`, `doc/board_evidence/2026-12-01/soak_overnight_2026-12-01_summary.txt`) |
| REQ-INT-3 | Counter replay against the trace | Equal cycle for cycle at every marker, in two programs | `tests/bench/hpm_check.py` | The soak reads `mhpmcounter3` to `16` on the board and the dashboard draws them (`doc/board_soak.md`, `doc/board_evidence/2026-11-30/d1_dashboard_capture_2026-11-30.png`); cycle counts in the bring-up and ML-KEM runs come from `mcycle`; not compared with a replay on the board |
| REQ-INT-4 | Not covered: the GPIO interrupt is untested | Not covered | `README.md` | — |
| REQ-FPGA-1 | Vivado 2025.2 out-of-context run | Maps and routes; 11,889 LUTs of 63,400 | `README.md` | Full builds of the board top level place, route and meet timing on the xc7a100t, and load and run (`doc/board_bringup.md`, `doc/board_evidence/2026-11-30/d0_board_uart_2026-11-30.log`) |
| REQ-FPGA-2 | Vivado timing, one run, about 1.5 MHz of placement noise | 63.9 MHz: the goal is not met. A one-off 10 ns run of the board's soak build (1 Dec 2026, not committed) gave WNS -7.404 ns, about 57 MHz achievable there (`doc/fmax_study.md`, which also holds a plan, not done) | `README.md` | — (the board runs at 50 MHz; 100 MHz was not run) |
| REQ-FPGA-3 | Vivado `report_power` at 40 C, still air, board build at 50 MHz | 0.287 W against the 2.0 W limit; a tool estimate, not a measurement | `doc/board_bringup.md` | — (no power measurement; the figures are tool estimates) |
| REQ-FPGA-4 | Board run of the bring-up program, its UART output against the simulation's counts | Equal: crc32 32,902 cycles and 31,245 instructions, fir 17,169 and 14,860, div 4,838 and 587, on the board at 50 MHz (30 Nov 2026), the same as the simulation of the same build; the reset button, LEDs and display (rungs 3 to 5) were left to the owner's eye and are not recorded | `doc/board_bringup.md` | Yes: `doc/board_bringup.md`, `doc/board_evidence/2026-11-30/d0_board_uart_2026-11-30.log` |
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
| REQ-VER-5 | SoC testbench and cocotb bench; six unit benches; the pyuvm D-cache environment | 30 of 30 and 14 of 14 pass; the unit benches (12 tests, 244 coverage bins with the cache environment) and the cache environment (11 tests at 4 sets and at 64) pass | `doc/verification/03-cocotb-pyuvm.md` | — |
| REQ-VER-6 | The site build | Fails on a figure not in its cited document | `site/build.py` | — |
| REQ-VER-7 | Mutation check: 108 seeded faults in seven blocks | 104 of 108 killed (96%); the 4 survivors change nothing visible at the block's pins | `doc/verification/03-cocotb-pyuvm.md` | — |
| REQ-VER-8 | UVM environment in xsim (`tests/uvm/run_uvm.sh`) | 56 of 56 runs pass; 72,086 instructions match Spike and 1,164 interrupts are checked; mutants killed as in the V4 write-up; local only, not a CI job | `doc/verification/04-uvm.md` | — |
