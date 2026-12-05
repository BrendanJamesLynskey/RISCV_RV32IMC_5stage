---
title: BRV32P Requirements Specification
docnum: BRV32P-RS
revision: 1.0
date: 2026-12-03
status: Released
abstract: The requirements of the BRV32P RISC-V core and its SoC, in the layout of ISO/IEC/IEEE 29148. Each of the 82 requirements has an identifier, an acceptance criterion, a verification method and a status, and the traceability table links each one to its evidence in the repository, including what ran on the FPGA board. The requirement, traceability and rationale tables are copied at build time from doc/specification.md, the maintained specification, so this document cannot disagree with it. Performance is specified by industry-standard benchmarks at the fixed 50 MHz board clock. 57 requirements are met, 12 partly met and 11 pending, and none is not met; each open one is listed with what comes next.
---

## Document control

| Item | Value |
|---|---|
| Document | BRV32P-RS, Requirements Specification |
| Product | BRV32P core and SoC, repository `BRV32P_RISCV_Core` |
| Owner | Brendan Lynskey |
| Source | `doc/formal/BRV32P-RS.md`; the requirement, traceability and rationale content is copied from `doc/specification.md` when the document is built |
| Build | `tools/docs/build_docs.py`; `site/docs/manifest.json` holds a hash of every source, so CI detects a PDF that was not rebuilt after its sources changed |
| Companion documents | BRV32P-DS Design Specification, BRV32P-VP Verification Plan, BRV32P-DSH Datasheet |

| Revision | Date | Description |
|---|---|---|
| 1.0 | 2026-12-03 | First issue of the formal document set. |

**Change control.** The specification in `doc/specification.md` is the controlled source of every requirement, acceptance
criterion and status. A change to it is a reviewed commit, and the git history records each one. This document adds the
context, the reading rules, the compliance summary and the verification-method mapping, and is reissued with a new
revision when they change. An acceptance criterion is never changed to turn a failure into a pass: a requirement that the
design does not meet stays **Not met** until the design meets it. The requirements have been revised as the project
developed; the specification's revision history is copied in the appendix (section 10).

## Introduction

### Purpose

This document states what the BRV32P core and SoC are required to do, how each requirement is checked, and whether it is
met today. It is written for an engineer who evaluates the core, uses it for research or teaching, or picks up the work.
For each requirement it gives the acceptance criterion that decides it, the verification method, the status and the
evidence.

The human work on the project was the specification and the verification and evaluation, by Brendan Lynskey; the
implementation was done by agents working under that direction.

### Scope

The requirements cover:

- the core: the RV32IMAC instruction set, the five-stage pipeline, the caches, the custom and ratified extensions, and
  the Machine-mode CSRs and counters;
- performance on standard benchmarks (CoreMark, Embench-IoT, ML-KEM) at the 50 MHz board clock;
- the SoC: the AXI4-Lite fabric, memory map, peripherals, secure boot and entropy source;
- the FPGA implementation on the Nexys A7-100T board, and the board-side test harness;
- an ASIC estimate of the same RTL on two open process kits;
- the software that runs on the core;
- the security and demonstration applications;
- the verification itself: what must be checked, and how.

Out of scope for this release: virtual memory, Supervisor and User modes, more than one hart, and silicon. The first
three are stated as limits in REQ-ISA-5 and REQ-SW-4. The ASIC figures are tool estimates on open process kits, not a
tape-out.

### Product overview

BRV32P is a 32-bit RISC-V core built from an original design, in Verilog-2001, with its SoC. Its main facts, from
`README.md` and `doc/specification.md`:

| Feature | Value |
|---|---|
| Instruction set | RV32IMAC (Machine mode only), the ratified B extension (Zba, Zbb, Zbs), Zcb, Zicond, and the ratified scalar-crypto extensions Zbkb, Zbkc, Zbkx, Zknd, Zkne, Zknh, the data-independent-timing set Zkt and the entropy source Zkr |
| Custom extensions | Xbrvdsp (40-bit multiply-accumulate, address generators, hardware loops, saturating and packed operations); finite-field operations for GF(2^8) and GF(2); packed arithmetic mod q for ML-KEM |
| Pipeline | Five stages, in order, full forwarding, stalls for load-use, mul-use and csr-use; selectable branch predictor (five kinds) |
| Caches | 8 KB two-way instruction cache; 2 KB two-way write-through data cache; peripheral window uncached |
| SoC | AXI4-Lite fabric with two masters and two slaves, 32 KB SRAM, GPIO, UART, timer, secure-boot ROM and fuse block |
| FPGA | Artix-7 xc7a100t on the Nexys A7-100T; every build runs at the fixed 50 MHz board clock |
| Performance | Specified by CoreMark/MHz, Embench-IoT and ML-KEM-512 cycles at the board clock |
| ASIC estimate | sky130 and ASAP7, routed with an open-source flow: clock, area and energy per kit (tool estimates) |
| Languages | Verilog-2001 for the design; SystemVerilog only in verification (SVA, UVM) |

The name "RV32IMC" in the repository title is historical: the core has since gained the A extension and the
extensions above.

### Definitions and abbreviations

| Term | Meaning |
|---|---|
| Acceptance criterion | The observable result that decides whether a requirement is met |
| ACVP | NIST's Automated Cryptographic Validation Protocol; its test vectors check the ML-KEM model |
| AXI4-Lite | The single-beat, memory-mapped subset of the AMBA AXI4 bus protocol |
| CI | Continuous integration: the checks run automatically on every push or pull request |
| CoreMark | EEMBC's small CPU benchmark (list, matrix, state machine, CRC), reported as iterations per second per MHz |
| CPI | Cycles per instruction |
| CSR | Control and status register |
| CTS | Clock-tree synthesis, a step of the ASIC flow |
| DRC | Design-rule check |
| ELF | The executable file format the toolchain produces |
| Embench-IoT | A suite of embedded workloads, scored as a geometric mean of speed (and of code size) relative to a reference core |
| kGE | Thousands of gate equivalents: area divided by the area of one two-input NAND gate of the same kit |
| Lockstep | Running the RTL and the Spike reference model side by side and comparing every retired instruction |
| ML-KEM | Module-lattice key-encapsulation mechanism, FIPS 203; ML-KEM-512 is its smallest parameter set |
| MMIO | Memory-mapped input and output |
| MMU | Memory-management unit |
| OOC | Out of context: a Vivado implementation of the design alone, without the board's top level |
| PDK | Process design kit |
| pqm4 | The benchmarking project whose Cortex-M4 cycle counts are the ML-KEM comparison |
| SAIF | Switching Activity Interchange Format: toggle counts from simulation, used for power estimates |
| Spike | The RISC-V ISA simulator used as the reference model |
| SVA | SystemVerilog Assertions, used for the formal proofs |
| TVLA | Test vector leakage assessment: a fixed-versus-random Welch t-test, threshold absolute t above 4.5 |
| WNS | Worst negative slack of a timing analysis |
| Xbrvdsp | The core's custom DSP extension |
| Zk*, Zkr, Zkt | RISC-V scalar-cryptography extensions: crypto instructions, entropy source, data-independent timing |

### References

Repository documents (paths from the repository root):

| Reference | Document |
|---|---|
| [R1] | `doc/specification.md`: the specification, the controlled source of the requirements |
| [R2] | `README.md`: features, verification status, bugs found and fixed, FPGA results |
| [R3] | `doc/verification/README.md` and `doc/verification/testplan.md`: what the checks prove and do not prove |
| [R4] | `doc/board_evidence/README.md`: the board logs behind the Board column |
| [R5] | `doc/fmax_study.md`: the FPGA timing study, its plan for timing margin at 50 MHz, and the multiplier pipelining step with its ASIC results |
| [R6] | `doc/asic_estimate.md`: the ASIC flow, area, clock and energy estimates |
| [R7] | `doc/test_harness.md`: the in-FPGA test harness |
| [R8] | BRV32P-DS, BRV32P-VP, BRV32P-DSH: the companion formal documents |

External standards and specifications:

| Reference | Document |
|---|---|
| [S1] | ISO/IEC/IEEE 29148:2018, Systems and software engineering: Life cycle processes, Requirements engineering |
| [S2] | The RISC-V Instruction Set Manual, Volume I: Unprivileged ISA |
| [S3] | The RISC-V Instruction Set Manual, Volume II: Privileged Architecture |
| [S4] | RISC-V Cryptography Extensions, Volume I: Scalar and Entropy Source Instructions, v1.0 |
| [S5] | AMBA AXI and ACE Protocol Specification (AXI4-Lite), IHI 0022 |
| [S6] | FIPS 203, Module-Lattice-Based Key-Encapsulation Mechanism Standard (NIST, 2024) |
| [S7] | NIST SP 800-90B, Recommendation for the Entropy Sources Used for Random Bit Generation |
| [S8] | IEEE 1012, System, Software, and Hardware Verification and Validation (terms for the verification methods) |
| [S9] | EEMBC CoreMark, its source and run rules |
| [S10] | Embench-IoT, the embedded benchmark suite and its scoring scripts |
| [S11] | pqm4, the post-quantum cryptography benchmarks for the Cortex-M4 (the published ML-KEM-512 cycle counts) |

## Stakeholders and intended use

BRV32P is a portfolio-grade core: complete enough to run real programs, cryptography and an RTOS on a real board, and
documented well enough that every claim can be checked from the repository.

| Stakeholder | Interest | What they need from this document |
|---|---|---|
| Evaluator (an engineer in CPU design or verification) | Whether the core works, how that is known, and what is not done | The status of each requirement, its evidence, and the open items stated plainly |
| Researcher | A core to change and measure: predictors, caches, extensions, side channels | Requirements that fix the measured baseline and the conditions of each measurement |
| Teacher or student | A readable pipeline with its verification | The link from each requirement to the test or proof that checks it |
| Next engineer | Continuing the open work | Each open requirement with what comes next, and the rationale for each limit |
| Owner | A controlled, current specification | One source for requirements and status, built into this document |

Intended use:

- **On the FPGA board.** The SoC runs on the Nexys A7-100T at 50 MHz, loaded over JTAG, with programs loaded and
  checked over the UART.
- **In simulation.** The same RTL runs in Icarus Verilog, Verilator and the Vivado simulator, in lockstep with Spike.
- **As an ASIC estimate.** The core's RTL is placed and routed on sky130 and ASAP7 to estimate area, clock rate and
  energy. The results are tool estimates; no silicon is made.

Not intended: production or safety-related use, use as a certified cryptographic module, or running an operating system
that needs virtual memory.

## Overall description

### Context

![BRV32P in context: the core inside its SoC on the Nexys A7-100T, the host PC that loads and checks programs, the toolchains that build, implement and prove it, and the reference models it is compared with. Structure drawn from README.md and doc/specification.md; no measured values.](fig/rs_context.svg)

The requirements apply to the boxes inside the board in Figure 1, and to the ASIC estimate. The host PC, the toolchains
and the reference models are outside the product. They are part of how each requirement is checked:

- Spike checks the instruction set, instruction by instruction.
- The QEMU model checks that one ELF gives the same result on a second implementation.
- The ML-KEM model, itself checked on NIST's ACVP vectors, checks the cryptography byte for byte.
- Vivado and the OpenROAD flow give the implementation figures.

### Operating environment

| Item | Environment |
|---|---|
| FPGA board | Digilent Nexys A7-100T, Artix-7 xc7a100tcsg324-1; 100 MHz oscillator, SoC clocked at 50 MHz; switches, buttons, LEDs, seven-segment display, VGA, PDM microphone, USB-UART and JTAG |
| FPGA tools | AMD Vivado 2025.2 for synthesis, place and route, timing, power and the xsim simulator |
| ASIC flow | OpenROAD-flow-scripts in a pinned container image, one script per kit (`asic/run_orfs.sh`); sky130 at the typical corner, ASAP7 at its default (fast) corner |
| Simulators | Icarus Verilog (Verilog-2001), Verilator, xsim; cocotb and pyuvm for the Python benches |
| Formal tools | riscv-formal and SymbiYosys (`sby`) |
| Software toolchain | `riscv64-unknown-elf-gcc`, bare metal; FreeRTOS |
| Reference models | Spike (with models of the custom extensions); the QEMU model of the SoC; the ML-KEM-512 model; Python models in the unit benches |
| Host | A Linux PC running the loader, soak, KEM and harness clients over the USB-UART |

### Constraints

- **Language.** The design is Verilog-2001. SystemVerilog is used only for assertions and the UVM bench, never
  synthesised.
- **Privilege.** Machine mode only. No MMU, no Supervisor or User mode, so no Linux on the RTL (REQ-ISA-5, REQ-SW-4).
- **One hart.** The A extension is specified for one hart with one word reservation (REQ-ISA-6).
- **Board.** The xc7a100t's resources (REQ-FPGA-1) and the board's power rating (REQ-FPGA-3) bound the SoC, and
  every build must remain verifiable on the project's own board (REQ-FPGA-6).
- **Clock.** The board clock is fixed at 50 MHz (REQ-FPGA-2), with at least +0.5 ns of setup slack (REQ-FPGA-5), so
  performance is stated in cycles and per MHz.
- **Open tools for the ASIC estimate.** Only open process kits and an open-source flow are used, so the ASIC figures are
  estimates. ASAP7 is a predictive academic kit, not a foundry process.
- **CI.** The CI machines have no Vivado. The UVM regression (REQ-VER-8) and the Vivado reports are run locally, and
  their logs are committed.

### Assumptions and dependencies

- Spike is taken as a correct model of the ratified ISA. Where it differs from the hardware's permitted behaviour,
  the difference is explained, not hidden: for example, its handling of a reservation at its 5,000-instruction quantum
  in the board soak (REQ-ISA-6).
- Every published figure is read from a document in the repository (REQ-VER-6). Each figure is labelled as a board
  measurement, a simulation result or a tool estimate.
- Tool estimates (Vivado timing and power, the OpenROAD reports) are taken as estimates. A requirement whose criterion
  needs a measurement is not marked Met on an estimate alone (REQ-FPGA-3).
- The board work depends on access to the board. Requirements whose board phase has not run are Pending or Partly met
  and say so.

## How to read a requirement

Each requirement is one row: **ID**, **Requirement** (what must be true), **Acceptance criterion** (the observable
result that decides it) and **Status**. Its verification method, result and evidence are in the traceability table
(section 8), and the reason for it is in the rationale (section 9).

### Identifiers

Identifiers have the form `REQ-<area>-<n>`. The numbers are stable: a requirement keeps its number when others are added,
which is why REQ-VER-7 is listed before REQ-VER-6.

| Area | Prefix | Count | Covers |
|---|---|---|---|
| ISA and compliance | ISA | 6 | The instruction set, traps, formal checking of the retire stream, the A extension |
| Micro-architecture and performance | UA | 5 | Pipeline, cycle accounting, branch prediction, caches, FENCE.I |
| Performance on standard benchmarks | PERF | 4 | CoreMark/MHz, Embench-IoT, ML-KEM against published figures, no unrecorded slowdown |
| Extensions | EXT | 5 | Xbrvdsp, scalar crypto, Zkt, finite fields, mod-q for ML-KEM |
| Memory system and bus | MEM | 3 | AXI4-Lite fabric, memory map, data cache under load |
| Interrupts, traps, CSRs and counters | INT | 4 | Interrupts, the CSR subset, the performance counters |
| FPGA implementation | FPGA | 6 | Fit, the 50 MHz board clock, power, board cycle counts, timing margin, verifiable on the board |
| ASIC estimate | ASIC | 3 | Routing on two kits; clock, area and benchmarks per kit; energy per operation |
| Software | SW | 4 | Toolchain, FreeRTOS, a second implementation, Linux |
| Security and demonstrations | SEC | 7 | Secure boot, audio, dashboard, constant time, entropy source, masking, leakage |
| On-die voltage sensor | VS | 6 | Sensitivity, noise, bandwidth, linearity, agreement, usefulness |
| In-FPGA test harness | TH | 19 | The board-side harness that lets one test run in simulation and on the board |
| Verification | VER | 8 | What the verification itself must do |

### Verification methods

The four methods of ISO/IEC/IEEE 29148 and IEEE 1012 are mapped from how each requirement is actually checked, as
recorded in the "Verified by" column of the traceability table:

| Method | Meaning here | Typical evidence |
|---|---|---|
| **Test** (T) | The design, or the board, is run with defined stimulus and its results are compared with a reference or a pass/fail criterion | Spike lockstep, directed and random tests, unit benches, UVM, board runs compared with simulation |
| **Analysis** (A) | A result is derived by proof, by a tool's model or by calculation, rather than by running the design to a pass/fail check | riscv-formal and SVA proofs, Vivado timing and power, the OpenROAD reports, the leakage assessment on a power model |
| **Inspection** (I) | Examination of the design, the documents or the configuration against the requirement | RTL review, structural checks of connectivity, documents and site sections reviewed |
| **Demonstration** (D) | The function is shown working, observed rather than measured against a numeric criterion | The board build loads and runs; a frame grab of the dashboard; a boot log |

Mapping by area (requirement numbers; the primary method first, and a requirement checked more than one way appears
under each):

| Area | Test | Analysis | Inspection | Demonstration |
|---|---|---|---|---|
| ISA | 1, 2, 3, 6 | 4, 6 | 5 | — |
| UA | 1, 2, 3, 4, 5 | 3, 4 | — | — |
| PERF | 1, 2, 3, 4 | 1, 2, 3 | — | — |
| EXT | 1, 2, 3, 4, 5 | — | — | — |
| MEM | 2, 3 | 1 | — | — |
| INT | 1, 2, 3, 4 | — | — | — |
| FPGA | 4, 6 | 1, 2, 3, 5, 6 | — | 1, 6 |
| ASIC | — | 1, 2, 3 | — | — |
| SW | 1, 2, 3 | — | — | 4 |
| SEC | 1, 2, 3, 4, 5, 6 | 1, 3, 5, 7 | — | 1, 3 |
| VS | 1 to 6 | — | — | — |
| TH | 1 to 4, 6 to 13, 15, 19 | 1, 14 | 4, 5, 16, 17, 18 | — |
| VER | 1, 3 to 8 | 2 | 1, 2 | — |

### Status values

| Status | Meaning |
|---|---|
| **Met** | A measurement or proof in the repository backs it. REQ-ISA-5 reads "Met (as scoped)": a stated limit, counted as Met. |
| **Partly met** | Met in part, or checked only to a bound. The gap is stated in the traceability row and the rationale. |
| **Not met** | The design does not meet it today. |
| **Pending** | Specified, but not built or not run. |

The **Board** column of the traceability table records what ran on the real board for each requirement, with the
document and log that show it, or a dash if nothing did. A dash is not a failure: many criteria need no board run.

## Requirements

The tables in this section are copied, unedited, from `doc/specification.md` when the document is built.

### ISA and compliance

The core implements RV32IMAC in Machine mode, with the ratified B extension, Zcb and Zicond (REQ-ISA-7, REQ-ISA-8), checked instruction by instruction against Spike and, for the retire
stream, by bounded proof. The A extension is specified for one hart. Virtual memory is a stated limit.

@@table doc/specification.md "ISA and compliance" 1@@

### Micro-architecture and performance

The pipeline is fixed at five stages with full forwarding. Every lost cycle is attributed to exactly one of ten causes,
so the CPI figures can be explained, not only quoted. The branch predictor and the caches are parameters, and the sizes
shipped were chosen from measured sweeps.

@@table doc/specification.md "Micro-architecture and performance" 1@@

### Performance on standard benchmarks

Performance is specified by the benchmarks a reader can compare with other cores, at the fixed 50 MHz board clock:
CoreMark per MHz, Embench-IoT speed and size, and ML-KEM-512 Decaps cycles against the published Cortex-M4 figures.
Cycles, not clock rate, are the measure, because the clock is fixed (REQ-FPGA-2). Both industry benchmarks have been
run, in RTL simulation (`doc/industry_benchmarks.md`): CoreMark 2.66 CoreMark/MHz at `-O2` and 3.01 at
`-O3 -funroll-loops` (REQ-PERF-1, Partly met: the default target of 2.5 is met and the 3.0 target for the fastest
configuration is reached in simulation, but no board run of at least 10 s has been made), and Embench IoT 1.0 at 0.78 per MHz for speed
and 1.20 for size, all 19 programs passing their checks (REQ-PERF-2, Met). ML-KEM Decaps takes 761,315 cycles
(simulation in lockstep with Spike, 8 KB I-cache and call and return prediction, 3 Dec 2026), under the portable-C Cortex-M4 figure.

@@table doc/specification.md "Performance on standard benchmarks" 1@@

### Extensions

Five instruction-set extensions: a custom DSP extension, the ratified scalar-crypto set with data-independent timing,
finite-field operations and the mod-q operations that accelerate ML-KEM. Each is checked against a Spike model or
software, and its cycle gain is measured.

@@table doc/specification.md "Extensions" 1@@

### Memory system and bus

The AXI4-Lite fabric is proved, not only tested. The memory map and the data cache under eviction are checked in
simulation.

@@table doc/specification.md "Memory system and bus" 1@@

### Interrupts, traps, CSRs and counters

Precise interrupts, the Machine-mode CSR subset and the hardware performance counters. The counters are checked
cycle by cycle against a software replay of the trace.

@@table doc/specification.md "Interrupts, traps, CSRs and counters" 1@@

### FPGA implementation

The SoC on the Nexys A7-100T, at the fixed 50 MHz board clock. Every board build meets timing there (REQ-FPGA-2), with
setup slack from +0.220 ns to +1.685 ns (Vivado, one run per build; with the 8 KB I-cache and call and return prediction of 3 Dec 2026 the board-top build has +0.910 ns and the soak build +0.695 ns, since then the other builds were rebuilt). REQ-FPGA-5 asks for at least +0.5 ns and is met: every board build has at least +0.5 ns (5 Dec 2026, main f6206cd, Vivado tool estimates, one run each): board top +1.238 ns, soak +1.397 ns, STFT +1.885 ns, STFT with the test harness +1.620 ns, dashboard with the test harness +1.937 ns, ML-KEM +1.238 ns (the board top's netlist with another program) and secure boot +0.907 ns. Every build has run on the project's own board (REQ-FPGA-6). The out-of-context Fmax of the
SoC without the board's top level, 65.6 MHz (WNS −5.24 ns, 5 Dec 2026, after the read-only CSR fix: a tie inside the noise) and before it 66.1 MHz ([R5], 4 Dec 2026, with the counters counted one cycle late, Zcb and Zicond; 60.0 MHz before the late count, with the 8 KB I-cache and call and return prediction; 57.2 MHz before call and return prediction and 58.7 MHz with the 2 KB I-cache, the same path, inside the run-to-run noise; tool estimate), is reported as a characteristic. REQ-FPGA-3 rests on
a tool estimate and is therefore Partly met.

@@table doc/specification.md "FPGA implementation" 1@@

### ASIC estimate on open process kits

The same core RTL, routed on sky130 and ASAP7 with an open-source flow. All figures are tool estimates; benchmark
times at these clocks are extrapolations (cycles measured in simulation, clock estimated). REQ-ASIC-2 asks the
estimate to state, per kit, the clock reached, the area and the standard benchmarks at that clock, and is Partly met:
the clock, the area and the extrapolated benchmarks are reported, and the ASAP7 area in kGE is not. The routed results
([R6], 2 Dec 2026):

- sky130: 88.7 MHz (WNS −1.28 ns at a 10 ns constraint), 0.711 mm² of standard cells, about 190 kGE;
- ASAP7: 781 MHz (WNS −280 ps at a 1,000 ps constraint), 0.0111 mm².

Extrapolated from the simulated cycles of the same build, which has the 2 KB I-cache (the configuration put through the chip flow; the 8 KB default has not been; an extrapolation, not a measurement of silicon): about 224 CoreMark and
ML-KEM-512 Decaps in about 9.0 ms on sky130, and about 1,976 CoreMark and Decaps in about 1.02 ms on ASAP7.

@@table doc/specification.md "ASIC estimate on open process kits" 1@@

### Software

Bare-metal C and assembly with the standard toolchain, FreeRTOS, and one ELF on two implementations. Linux is pending on
an MMU and Supervisor mode, which the core does not have.

@@table doc/specification.md "Software" 1@@

### Security, demonstrations and the voltage sensor

Secure boot, constant-time ML-KEM Decaps (on the board as well as in simulation), an entropy source, masked ML-KEM and a
leakage assessment, with two demonstrations. The masking and leakage requirements are deliberately strict: first-order
security is claimed only as far as the simulated assessment shows it, and the board capture is a separate, later step.

The same table holds the six requirements of the on-die voltage sensor (REQ-VS), a delay-line sensor built to measure the
core's supply. The sensor is built and simulated; its requirements need board measurements and are Pending.

@@table doc/specification.md "Security and demonstration applications" 1@@

### In-FPGA test harness

A hardware frame decoder on the UART receive pin that lets one test run in simulation and on the board. It overrides
the switches and buttons, resets or holds the SoC, and snapshots its state. Its design and every register are in [R7],
and its acceptance tests ran on the board on 1 Dec 2026.

@@table doc/specification.md "In-FPGA test harness" 1@@

### Verification requirements

Requirements on the verification itself:

- an independent reference model for every instruction;
- proof as well as test;
- random programs with stated coverage;
- benches shown able to fail;
- every published number traceable to a document.

@@table doc/specification.md "Verification requirements" 1@@

## Compliance summary

### Status by area

Counted from the status column of the requirement tables in `doc/specification.md` on 3 December 2026, by
`doc/formal/fig/make_rs_figs.py` (which prints the same counts when it draws Figure 2).

| Area | Met | Partly met | Not met | Pending | Total |
|---|---|---|---|---|---|
| ISA | 7 | 1 | 0 | 0 | 8 |
| UA | 4 | 1 | 0 | 0 | 5 |
| PERF | 1 | 2 | 0 | 1 | 4 |
| EXT | 5 | 0 | 0 | 0 | 5 |
| MEM | 3 | 0 | 0 | 0 | 3 |
| INT | 3 | 0 | 0 | 1 | 4 |
| FPGA | 4 | 2 | 0 | 0 | 6 |
| ASIC | 2 | 1 | 0 | 0 | 3 |
| SW | 3 | 0 | 0 | 1 | 4 |
| SEC | 3 | 4 | 0 | 0 | 7 |
| VS | 0 | 0 | 0 | 6 | 6 |
| TH | 19 | 0 | 0 | 0 | 19 |
| VER | 6 | 2 | 0 | 0 | 8 |
| **All** | **60** | **13** | **0** | **9** | **82** |

![Requirement status by area, counted from the status column of doc/specification.md (3 December 2026). A count of statuses, not a measurement.](fig/rs_compliance.svg)

The core, its extensions, the bus, the test harness, the board clock and the board results are met, and no
requirement is Not met. The open items fall into five groups:

- **Benchmarks.** CoreMark reaches 2.66 per MHz, meets its default target and reaches 3.0 for the fastest
  configuration in simulation (3.01), but has not been run on the board (REQ-PERF-1); the benchmark slowdown gate is not yet in CI
  (REQ-PERF-4). ML-KEM Decaps meets its minimum and is short of its target (REQ-PERF-3). Embench-IoT is reported
  (REQ-PERF-2, Met).
- **Timing margin.** Every board build has the +0.5 ns margin (REQ-FPGA-5), from one Vivado run each; slack moves by about 0.5 ns between runs, and the smallest is +0.907 ns (secure boot).
- **Bounded proofs.** Some proofs are bounded, or replace the multiplier and divider with stand-ins (REQ-ISA-4,
  REQ-UA-4, REQ-VER-2).
- **Board measurements not yet made.** Power, entropy, leakage, the voltage sensor and the FIR audio path.
- **Work not yet built.** Linux (an MMU), masked Keccak, the GPIO-interrupt test, and a reproducible mutant set for the
  directed tests.

### Open requirements

Every requirement that is not Met, with its present position and what comes next. "Next" restates the plan recorded in
the cited document; nothing below is claimed as done.

| ID | Status | Position | Next |
|---|---|---|---|
| REQ-ISA-4 | Partly met | riscv-formal: 115 of 115 checks pass to depth 12 to 28 in CI (3 Dec 2026). The multiplier and divider are stand-ins, and no full-depth run has been made | Next: the full-depth run, and the real multiplier and divider in the formal build ([R3]) |
| REQ-UA-4 | Partly met | The data cache is proved for one word to a bounded depth and checked under load. The instruction cache has no proof | Next: a proof for the instruction cache, and a deeper data-cache proof |
| REQ-PERF-1 | Partly met | 2.66 CoreMark/MHz at `-O2` (meets 2.5) and 3.01 at `-O3 -funroll-loops` (reaches 3.0), RTL simulation, validation passing, Spike lockstep, 8 KB I-cache and call and return prediction (2.56 and 2.91 before call and return prediction, 2.53 and 2.73 with the 2 KB I-cache). Lost cycles: load-use 32%, conditional-branch mispredicts 29%, multiply-use 15%, straddles 13%, jumps, calls and returns 5% (`doc/industry_benchmarks.md`) | Next: a board run of at least 10 s with the same cycle counts |
| REQ-PERF-3 | Partly met | ML-KEM-512 Decaps 761,315 cycles (simulation, lockstep with Spike, 8 KB I-cache and call and return prediction, 3 Dec 2026; 762,812 before call and return prediction, 800,126 with the 2 KB I-cache): under the portable-C Cortex-M4 figure of 888,653, and 1.78 times the hand-optimised 428,167 | Next: Keccak, about half of Decaps on this core |
| REQ-PERF-4 | Pending | Every benchmark run prints its cycles; no CI job compares them with a baseline | Next: a CI job that compares kernel cycles with a committed baseline and fails on an increase the pull request does not record as accepted |
| REQ-INT-4 | Pending | The GPIO interrupt has no test | Next: a directed test that drives the GPIO interrupt line, with a handler that re-enables interrupts to show nesting |
| REQ-FPGA-3 | Partly met | 0.287 W against the 2.0 W limit, a Vivado estimate | Next: a measurement of the board's power, which the criterion keeps separate from the estimate |
| REQ-FPGA-5 | Met | Setup slack at 50 MHz (Vivado, one run per build): every board build has at least +0.5 ns (5 Dec 2026, main f6206cd, Vivado tool estimates, one run each): board top +1.238 ns, soak +1.397 ns, STFT +1.885 ns, STFT with the test harness +1.620 ns, dashboard with the test harness +1.937 ns, ML-KEM +1.238 ns (the board top's netlist with another program) and secure boot +0.907 ns; before that, with the 8 KB I-cache and call and return prediction (3 Dec 2026) the board-top build +0.910 ns and the soak build +0.695 ns (+0.613 and +0.654 ns before call and return prediction); built before the 8 KB I-cache, with the 2 KB I-cache: bring-up +1.685 ns, STFT +1.160 and +0.928 ns, harness builds +0.503 to +0.572 ns, and an earlier soak build with the dashboard +0.220 ns | Counters counted one cycle late (step 1a of [R5], counter part, 3 Dec 2026, tool estimate, one run each): board top +1.960 ns, soak +1.079 ns, out-of-context Fmax 58.2 to 66.0 MHz. Next: the redirect part of the loop, aimed at margin rather than a higher clock; each new feature reports its effect on the slack |
| REQ-ASIC-2 | Partly met | Clock and area reported, tool estimates, for the 2 KB I-cache build put through the chip flow (the 8 KB default has not been): sky130 88.7 MHz, 0.711 mm², about 190 kGE; ASAP7 781 MHz, 0.0111 mm² ([R6]); extrapolated CoreMark about 224 and 1,976, Decaps about 9.0 ms and 1.02 ms | Next: the ASAP7 area in kGE |
| REQ-SW-4 | Pending | Linux boots on the QEMU model only. The A extension it needs is built | Next: an MMU, Supervisor mode and firmware to start the kernel |
| REQ-SEC-2 | Partly met | The audio path passes in simulation (FIR 287.2 cycles per sample plain, 89.7 with Xbrvdsp). The microphone path ran on the board in the STFT demonstration | Next: the FIR audio path on the board |
| REQ-SEC-5 | Partly met | The Zkr interface, the state machine and the health tests pass in simulation, and the access rules are proved. The ring-oscillator source is not yet on a board | Next: raw bits from the board, measured with the NIST SP 800-90B estimators, and the min-entropy per bit reported |
| REQ-SEC-6 | Partly met | Masked Decaps matches the unmasked results (+29.4% cycles for the reference C, +34.7% for Xbrvdsp), with zero cycle spread. Keccak and the re-encryption are not masked | Next: masked Keccak, a masked re-encryption, and Spike lockstep of the separated build in CI |
| REQ-SEC-7 | Partly met | Simulated assessment only (a Hamming-distance and Hamming-weight model): after share separation the masked windows pass first order, and the unmasked and broken builds fail | Next: the board capture with an external instrument on the board's supply, which needs the voltage-sensor path |
| REQ-VS-1 to REQ-VS-6 | Pending | The sensor is built, simulated with a behavioural delay model, placed and timed in Vivado | Next: board phases 2 to 4 of `doc/vsensor.md`: static calibration, idle noise, load steps with an external probe, then a sensor-only leakage test |
| REQ-VER-2 | Partly met | Formal checks run in CI with their depths stated. Some are bounded, and the instruction cache has no proof | Next: as REQ-ISA-4 and REQ-UA-4 |
| REQ-VER-4 | Partly met | Mutation results exist per extension (for example 11 of 11 for the A extension). The full mutant list, script and log are not in the repository, and no CI job runs them | Next: commit the mutant list, the script and a log, and run them in CI |

## Traceability

For each requirement: how it is verified, the result, the evidence in the repository, and what ran on the board. The
table is copied from `doc/specification.md` when the document is built.

@@table doc/specification.md "Traceability: requirement, how it is verified, result, evidence" 1@@

## Rationale (appendix)

Why each requirement is what it is: the trade-off behind it, the numbers, the alternative not taken and why its acceptance
criterion is a good test. One entry per requirement, each copied from the "Rationale" section of `doc/specification.md`
when the document is built.

#### REQ-ISA-1: RV32IMAC, compared with a reference model

@@include doc/specification.md "REQ-ISA-1: RV32IMAC, compared with a reference model"@@

#### REQ-ISA-2: compressed and 32-bit code mixed

@@include doc/specification.md "REQ-ISA-2: compressed and 32-bit code mixed"@@

#### REQ-ISA-3: Machine-mode traps, misaligned accesses trap

@@include doc/specification.md "REQ-ISA-3: Machine-mode traps, misaligned accesses trap"@@

#### REQ-ISA-4: proof over every instruction sequence

@@include doc/specification.md "REQ-ISA-4: proof over every instruction sequence"@@

#### REQ-ISA-5: a stated limit, no MMU

@@include doc/specification.md "REQ-ISA-5: a stated limit, no MMU"@@

#### REQ-ISA-6: atomics for one hart, one reservation

@@include doc/specification.md "REQ-ISA-6: atomics for one hart, one reservation"@@

#### REQ-ISA-7: the B extension, at the 50 MHz clock

@@include doc/specification.md "REQ-ISA-7: the B extension, at the 50 MHz clock"@@

#### REQ-ISA-8: Zcb and Zicond

@@include doc/specification.md "REQ-ISA-8: Zcb and Zicond"@@

#### REQ-UA-1: five stages with forwarding, three stall kinds

@@include doc/specification.md "REQ-UA-1: five stages with forwarding, three stall kinds"@@

#### REQ-UA-2: every lost cycle has one cause

@@include doc/specification.md "REQ-UA-2: every lost cycle has one cause"@@

#### REQ-UA-3: selectable branch predictors, measured

@@include doc/specification.md "REQ-UA-3: selectable branch predictors, measured"@@

#### REQ-UA-4: an 8 KB instruction cache and a 2 KB data cache, two-way, write-through, peripherals uncached

@@include doc/specification.md "REQ-UA-4: an 8 KB instruction cache and a 2 KB data cache, two-way, write-through, peripherals uncached"@@

#### REQ-UA-5: stores seen by later fetches after FENCE.I

@@include doc/specification.md "REQ-UA-5: stores seen by later fetches after FENCE.I"@@

#### REQ-PERF-1: CoreMark per MHz

@@include doc/specification.md "REQ-PERF-1: CoreMark per MHz"@@

#### REQ-PERF-2: Embench-IoT speed and size

@@include doc/specification.md "REQ-PERF-2: Embench-IoT speed and size"@@

#### REQ-PERF-3: ML-KEM against the published Cortex-M4 figures

@@include doc/specification.md "REQ-PERF-3: ML-KEM against the published Cortex-M4 figures"@@

#### REQ-PERF-4: no unrecorded slowdown

@@include doc/specification.md "REQ-PERF-4: no unrecorded slowdown"@@

#### REQ-EXT-1: a 40-bit accumulator with 8 guard bits

@@include doc/specification.md "REQ-EXT-1: a 40-bit accumulator with 8 guard bits"@@

#### REQ-EXT-2: standard scalar-crypto encodings

@@include doc/specification.md "REQ-EXT-2: standard scalar-crypto encodings"@@

#### REQ-EXT-3: data-independent time for the crypto instructions

@@include doc/specification.md "REQ-EXT-3: data-independent time for the crypto instructions"@@

#### REQ-EXT-4: finite-field instructions with a programmable polynomial

@@include doc/specification.md "REQ-EXT-4: finite-field instructions with a programmable polynomial"@@

#### REQ-EXT-5: packed arithmetic mod q for ML-KEM

@@include doc/specification.md "REQ-EXT-5: packed arithmetic mod q for ML-KEM"@@

#### REQ-MEM-1: AXI4-Lite fabric with a priority arbiter

@@include doc/specification.md "REQ-MEM-1: AXI4-Lite fabric with a priority arbiter"@@

#### REQ-MEM-2: a small, partially decoded memory map

@@include doc/specification.md "REQ-MEM-2: a small, partially decoded memory map"@@

#### REQ-MEM-3: correct data under load, including eviction

@@include doc/specification.md "REQ-MEM-3: correct data under load, including eviction"@@

#### REQ-INT-1: precise timer and UART-receive interrupts

@@include doc/specification.md "REQ-INT-1: precise timer and UART-receive interrupts"@@

#### REQ-INT-2: the Machine-mode CSR subset

@@include doc/specification.md "REQ-INT-2: the Machine-mode CSR subset"@@

#### REQ-INT-3: 64-bit cycle and instruction counters, ten cause counters

@@include doc/specification.md "REQ-INT-3: 64-bit cycle and instruction counters, ten cause counters"@@

#### REQ-INT-4: the GPIO interrupt and nesting

@@include doc/specification.md "REQ-INT-4: the GPIO interrupt and nesting"@@

#### REQ-FPGA-1: the whole SoC fits the xc7a100t

@@include doc/specification.md "REQ-FPGA-1: the whole SoC fits the xc7a100t"@@

#### REQ-FPGA-2: the 50 MHz board clock

@@include doc/specification.md "REQ-FPGA-2: the 50 MHz board clock"@@

#### REQ-FPGA-3: board power at most 2.0 W

@@include doc/specification.md "REQ-FPGA-3: board power at most 2.0 W"@@

#### REQ-FPGA-4: the board's cycle counts equal simulation

@@include doc/specification.md "REQ-FPGA-4: the board's cycle counts equal simulation"@@

#### REQ-FPGA-5: timing margin, kept as features are added

@@include doc/specification.md "REQ-FPGA-5: timing margin, kept as features are added"@@

#### REQ-FPGA-6: verifiable on the project's own board

@@include doc/specification.md "REQ-FPGA-6: verifiable on the project's own board"@@

#### REQ-ASIC-1: the same RTL on two open process kits

@@include doc/specification.md "REQ-ASIC-1: the same RTL on two open process kits"@@

#### REQ-ASIC-2: clock, area and benchmarks per process kit

@@include doc/specification.md "REQ-ASIC-2: clock, area and benchmarks per process kit"@@

#### REQ-ASIC-3: energy per polynomial product from simulated activity

@@include doc/specification.md "REQ-ASIC-3: energy per polynomial product from simulated activity"@@

#### REQ-SW-1: standard toolchain, bare metal

@@include doc/specification.md "REQ-SW-1: standard toolchain, bare metal"@@

#### REQ-SW-2: FreeRTOS on the core

@@include doc/specification.md "REQ-SW-2: FreeRTOS on the core"@@

#### REQ-SW-3: one ELF on a second implementation

@@include doc/specification.md "REQ-SW-3: one ELF on a second implementation"@@

#### REQ-SW-4: Linux on the RTL

@@include doc/specification.md "REQ-SW-4: Linux on the RTL"@@

#### REQ-SEC-1: secure boot with a hardware comparison

@@include doc/specification.md "REQ-SEC-1: secure boot with a hardware comparison"@@

#### REQ-SEC-2: a microphone-to-audio demonstration

@@include doc/specification.md "REQ-SEC-2: a microphone-to-audio demonstration"@@

#### REQ-SEC-3: a counter dashboard from the performance counters

@@include doc/specification.md "REQ-SEC-3: a counter dashboard from the performance counters"@@

#### REQ-SEC-4: Decaps takes the same cycles for valid and tampered input

@@include doc/specification.md "REQ-SEC-4: Decaps takes the same cycles for valid and tampered input"@@

#### REQ-SEC-5: a Zkr entropy source with hardware health tests

@@include doc/specification.md "REQ-SEC-5: a Zkr entropy source with hardware health tests"@@

#### REQ-SEC-6: first-order masked ML-KEM Decaps

@@include doc/specification.md "REQ-SEC-6: first-order masked ML-KEM Decaps"@@

#### REQ-SEC-7: a leakage assessment of the masked Decaps

@@include doc/specification.md "REQ-SEC-7: a leakage assessment of the masked Decaps"@@

#### REQ-VS-1: sensor sensitivity in counts per mV

@@include doc/specification.md "REQ-VS-1: sensor sensitivity in counts per mV"@@

#### REQ-VS-2: noise floor in mV

@@include doc/specification.md "REQ-VS-2: noise floor in mV"@@

#### REQ-VS-3: bandwidth, step response and load sweep

@@include doc/specification.md "REQ-VS-3: bandwidth, step response and load sweep"@@

#### REQ-VS-4: linearity and drift

@@include doc/specification.md "REQ-VS-4: linearity and drift"@@

#### REQ-VS-5: agreement with an external instrument

@@include doc/specification.md "REQ-VS-5: agreement with an external instrument"@@

#### REQ-VS-6: usefulness: per-cycle core activity

@@include doc/specification.md "REQ-VS-6: usefulness: per-cycle core activity"@@

#### REQ-VER-1: every instruction compared with a reference model

@@include doc/specification.md "REQ-VER-1: every instruction compared with a reference model"@@

#### REQ-VER-2: proofs for the retire stream and the bus

@@include doc/specification.md "REQ-VER-2: proofs for the retire stream and the bus"@@

#### REQ-VER-3: random programs and functional coverage, with the gaps listed

@@include doc/specification.md "REQ-VER-3: random programs and functional coverage, with the gaps listed"@@

#### REQ-VER-4: directed tests detect seeded faults

@@include doc/specification.md "REQ-VER-4: directed tests detect seeded faults"@@

#### REQ-VER-5: unit and SoC benches

@@include doc/specification.md "REQ-VER-5: unit and SoC benches"@@

#### REQ-VER-7: the benches can fail

@@include doc/specification.md "REQ-VER-7: the benches can fail"@@

#### REQ-VER-6: every published number comes from a document

@@include doc/specification.md "REQ-VER-6: every published number comes from a document"@@

#### REQ-VER-8: interrupts at random times, with the memory timing varied

@@include doc/specification.md "REQ-VER-8: interrupts at random times, with the memory timing varied"@@

#### REQ-TH-1: the harness is a build option

@@include doc/specification.md "REQ-TH-1: the harness is a build option"@@

#### REQ-TH-2: per-bit override of the switches and buttons

@@include doc/specification.md "REQ-TH-2: per-bit override of the switches and buttons"@@

#### REQ-TH-3: the physical switches are the default

@@include doc/specification.md "REQ-TH-3: the physical switches are the default"@@

#### REQ-TH-4: synchronised inputs

@@include doc/specification.md "REQ-TH-4: synchronised inputs"@@

#### REQ-TH-5: the harness cannot reach memory or security state

@@include doc/specification.md "REQ-TH-5: the harness cannot reach memory or security state"@@

#### REQ-TH-6: soft reset and hold

@@include doc/specification.md "REQ-TH-6: soft reset and hold"@@

#### REQ-TH-7: an atomic snapshot

@@include doc/specification.md "REQ-TH-7: an atomic snapshot"@@

#### REQ-TH-8: framing and errors

@@include doc/specification.md "REQ-TH-8: framing and errors"@@

#### REQ-TH-9: works when the CPU does not

@@include doc/specification.md "REQ-TH-9: works when the CPU does not"@@

#### REQ-TH-10: coexistence with the existing protocols

@@include doc/specification.md "REQ-TH-10: coexistence with the existing protocols"@@

#### REQ-TH-11: replies share the transmit line

@@include doc/specification.md "REQ-TH-11: replies share the transmit line"@@

#### REQ-TH-12: baud independence

@@include doc/specification.md "REQ-TH-12: baud independence"@@

#### REQ-TH-13: the CPU can use the harness too

@@include doc/specification.md "REQ-TH-13: the CPU can use the harness too"@@

#### REQ-TH-14: a small, cheap test feature

@@include doc/specification.md "REQ-TH-14: a small, cheap test feature"@@

#### REQ-TH-15: one test, two targets

@@include doc/specification.md "REQ-TH-15: one test, two targets"@@

#### REQ-TH-16: the permitted differences are listed

@@include doc/specification.md "REQ-TH-16: the permitted differences are listed"@@

#### REQ-TH-17: shown on the site

@@include doc/specification.md "REQ-TH-17: shown on the site"@@

#### REQ-TH-18: documentation for the next engineer

@@include doc/specification.md "REQ-TH-18: documentation for the next engineer"@@

#### REQ-TH-19: local or remote, chosen at the board

@@include doc/specification.md "REQ-TH-19: local or remote, chosen at the board"@@

## Specification revision history (appendix)

Copied from the "Revision history" section of `doc/specification.md` when the document is built. The figures in each
row are those at the time of that revision.

@@include doc/specification.md "Revision history"@@
