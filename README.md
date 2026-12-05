# BRV32P — 5-Stage Pipelined RV32IMAC RISC-V SoC

A synthesisable RV32IMAC RISC-V SoC implemented in Verilog-2001.

**The name.** BRV32P is a core name, not an ISA string: **B** for Brendan's, **RV32** for the 32-bit RISC-V base, **P** for pipelined (five stages). The core implements the ratified B (bit-manipulation) extension, Zba, Zbb and Zbs (the B in the name stands for Brendan's, not for this extension) with Zcb and Zicond; it does not implement the draft P (packed-SIMD) extension. Its ISA string is `RV32IMACB_Zicond_Zicsr_Zifencei_Zcb_Zba_Zbb_Zbkb_Zbkc_Zbkx_Zbs_Zknd_Zkne_Zknh_Zkr_Zkt_Xbrvdsp`, Machine mode only, and `misa` reads `0x40001107` (I, M, A, C, B; the P bit clear). Xbrvdsp is a custom extension in the custom-0 and custom-1 opcode spaces.

Features a classic 5-stage in-order pipeline with full forwarding, 2-way set-associative caches, an AXI4-Lite bus fabric, and an M-extension multiply/divide unit.


### Results at a glance

- **A core built from an original design, checked against an independent reference:** every retired instruction of the ISA tests is compared with Spike on every push, and the riscv-formal checks pass on the retire stream ([Verification status](#verification-status)).
- **431,759 random programs run on the FPGA board, each checked against Spike, with no core mismatches.** The soak found a bug only a board run could expose; it is fixed, a directed test catches it, and the 49 former failures match ([doc/board_soak.md](doc/board_soak.md)).
- **ML-KEM-512 on the board, with constant-time Decaps measured there:** KeyGen, Encaps and Decaps take the cycles the simulation predicts, and Decaps takes equal cycles for valid and tampered ciphertexts for six keys ([doc/kem_demo.md](doc/kem_demo.md), [doc/constant_time.md](doc/constant_time.md)).
- **Secure boot on the board:** a genuine image boots, an image with one bit flipped is refused ([doc/secure_boot.md](doc/secure_boot.md)).
- **A real-time spectrogram on the board:** with the Xbrvdsp DSP extension the core keeps real time with 0 frames dropped; plain RV32IMC does not ([doc/stft_demo.md](doc/stft_demo.md)).
- **CoreMark on the board:** 2.73 CoreMark/MHz at `-O2` and 3.12 at `-O3 -funroll-loops` (B extension; Nexys A7 at 50 MHz, 2,000 iterations, over 10 s, validated; 5 Dec 2026), and with the testbench's reset address the board's cycle count equals the simulation's exactly ([doc/industry_benchmarks.md](doc/industry_benchmarks.md#coremark-on-the-board)).
- **Industry-standard benchmarks in RTL simulation:** 2.66 CoreMark/MHz at `-O2` (3.01 at `-O3 -funroll-loops`; 2.74 and 3.13 when the compiler uses the B extension, Zba, Zbb and Zbs, which cost about 400 LUTs and kept +1.54 ns and +0.67 ns of setup slack on the two board builds, tool estimates: [doc/b_extension.md](doc/b_extension.md); Zcb and Zicond on top of it cut CoreMark's code by 3% and move its speed by +1.0% and -1.4%, and the soak board build then has +0.26 ns, below the +0.5 ns target: [doc/zcb_zicond.md](doc/zcb_zicond.md)) and an Embench IoT speed of 0.78 per MHz against its Cortex-M4 reference, with the lost cycles attributed: in CoreMark to load-use, conditional branches, multiply-use and straddles. Call and return prediction (the BTB learns jumps, a 4-entry return-address stack predicts returns) took CoreMark from 2.56 to 2.66 and Embench from 0.75 to 0.78, with the stack depth, JALR handling and BTB size chosen by measurement ([doc/branch_prediction.md](doc/branch_prediction.md#jumps-calls-and-returns)). The instruction cache's size was chosen from these benchmarks: 8 KB instead of 2 KB took Embench from 0.59 to 0.75 per MHz with no benchmark slower, within the board's timing margin ([doc/industry_benchmarks.md](doc/industry_benchmarks.md), [doc/cache_sweeps.md](doc/cache_sweeps.md)).
- **A specification with evidence for each requirement**, including a traceability table with a board column ([doc/specification.md](doc/specification.md)).

Results are labelled as board measurements, simulation or tool results throughout, so the evidence behind each number is clear.

---

## Features

| Category | Detail |
|---|---|
| **ISA** | RV32IMACB — Base Integer, Multiply/Divide, Atomics (LR.W, SC.W and the nine AMO*.W for one hart; word reservation cleared by SC, traps and MRET; `misa` reads `0x40001107`; [doc/a_extension.md](doc/a_extension.md)), Compressed, and the ratified bit-manipulation extension B (**Zba**, **Zbb**, **Zbs**: address shifts-and-add, count, min/max, sign and zero extension, rotate, byte reverse, single-bit operations; [doc/b_extension.md](doc/b_extension.md)), **Zcb** (eleven 16-bit forms of byte and halfword loads and stores, extensions, `not` and `mul`) and **Zicond** (`czero.eqz`, `czero.nez`) ([doc/zcb_zicond.md](doc/zcb_zicond.md)) — with the ratified scalar-crypto extensions **Zbkb**, **Zbkc**, **Zbkx**, **Zknh**, **Zkne** and **Zknd** ([doc/crypto_extensions.md](doc/crypto_extensions.md)), plus **Xbrvdsp**, its own DSP extension (multiply-accumulate into a 40-bit accumulator, address generators that load and step a pointer in one instruction (linear or bit-reversed), a hardware loop, saturating and packed-halves arithmetic, a packed GF(2⁸) multiply, and packed arithmetic mod q with NTT butterflies for ML-KEM; [doc/dsp_extension.md](doc/dsp_extension.md), [doc/finite_fields.md](doc/finite_fields.md), [doc/lattice_crypto.md](doc/lattice_crypto.md)) |
| **Pipeline** | 5-stage (IF / ID / EX / MEM / WB), in-order |
| **Hazards** | Full data forwarding; load-use, mul-use and csr-use stalls; flush on misprediction |
| **Branch prediction** | 2-bit saturating BHT + Branch Target Buffer (BTB) for branches and jumps + 4-entry return-address stack |
| **I-cache** | 2-way set-associative, 8 KB (the default since 2 Dec 2026, chosen from Embench IoT and CoreMark within the board's timing margin; [doc/cache_sweeps.md](doc/cache_sweeps.md)), 16-byte lines, read-only (filled on a miss), in block RAM |
| **D-cache** | 2-way set-associative, 2 KB, write-through; the peripheral window is uncached |
| **Bus** | AXI4-Lite, 2-master / 2-slave interconnect with priority arbiter |
| **Memory** | 32 KB unified backing SRAM |
| **Peripherals** | GPIO (with interrupts), UART (8N1 TX/RX), Timer/counter |
| **CSRs** | Machine-mode subset: `mstatus`, `misa`, `mie`, `mip`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mhartid`, `mcountinhibit`, and the Zkr `seed`; the 64-bit counters `mcycle`/`minstret` with their high halves and the user aliases `cycle`/`instret` ([doc/performance_counters.md](doc/performance_counters.md)) |
| **Toolchain** | Icarus Verilog 10.1+ (`-g2005`); CocoTB for Python-based tests |

### Languages

The hardware is **Verilog-2001 only**. SystemVerilog appears **only in verification**, for SystemVerilog
Assertions (SVA), which plain Verilog cannot express. No SystemVerilog is synthesised.

| What | Language | Where |
|---|---|---|
| The design: core, caches, bus, peripherals, board top level | Verilog-2001 | `rtl/` |
| Simulation testbenches | Verilog-2001 | `tb/`, `tests/isa/tb_isa.v` |
| Formal properties (SVA) and the riscv-formal wrapper | SystemVerilog (assertions only) | `tests/formal/` (plus the vendored checks in `third_party/riscv-formal`) |
| Unit benches and reference models | Python (cocotb, pyuvm, Hypothesis) | `cocotb/`, `fpga/audio/test/`, `tests/units/`, `tests/pyuvm/` |
| Firmware, benchmarks, ML-KEM, FreeRTOS port, boot ROM | C and RISC-V assembly | `tests/`, `rtos/`, `fpga/`, `board/sw/` |
| Coverage and trace analyser | Rust | `tools/covtrace/` |
| FPGA build scripts | Tcl (Vivado) | `scripts/`, `board/` |

A SystemVerilog UVM bench ([doc/verification/04-uvm.md](doc/verification/04-uvm.md)) runs in xsim; like the SVA, it is test code only.

---

## Pipeline Overview

```
        ┌──────┐   ┌──────┐   ┌──────┐   ┌──────┐   ┌──────┐
 PC ──► │  IF  │──►│  ID  │──►│  EX  │──►│ MEM  │──►│  WB  │
        └──────┘   └──────┘   └──────┘   └──────┘   └──────┘
            ▲          │          │          │
            │   BTB/BHT│   fwd ◄──┘──────── ┘  (EX→EX, MEM→EX)
            └──────────┘
                 branch resolve / flush
```

- **Forwarding paths:** EX/MEM → EX (ALU result), MEM/WB → EX (load result after one stall cycle)
- **Compressed decode:** 16-bit RV32C instructions are expanded to 32-bit equivalents in the second fetch stage (IF2) before entering the main decode path
- **M-extension:** Multiplies compute in MEM, on one 33×33 signed multiplier for all four forms (a dependent instruction waits one cycle, as after a load); divides use a 32-step restoring divider in EX, which stalls the pipeline until the result is ready

---

## Memory Map

| Address Range | Size | Description |
|---|---|---|
| `0x0000_0000` – `0x0000_7FFF` | 32 KB | Unified SRAM (instruction + data) |
| `0x2000_0000` – `0x2000_00FF` | 256 B | GPIO registers |
| `0x2000_0100` – `0x2000_01FF` | 256 B | UART registers |
| `0x2000_0200` – `0x2000_02FF` | 256 B | Timer registers |

Decoding is partial. Any address with bits [31:28] = `0x2` goes to the peripheral bridge, which decodes bits
[11:8]. Every other address aliases the 32 KB SRAM. For example, `0x1000_0000` is SRAM address 0, the start of
the program.

---

## Directory Structure

```
BRV32P_RISCV_Core/
├── rtl/
│   ├── pkg/
│   │   ├── brv32p_defs.vh            # Shared definitions (`include file)
│   │   └── brv32p_bp.vh              # Branch predictor parameter defaults (BP_KIND_DEFAULT etc.)
│   ├── core/
│   │   ├── brv32p_core.v             # 5-stage pipeline top
│   │   ├── decoder.v                 # RV32IMC (+ Xbrvdsp) instruction decoder
│   │   ├── compressed_decoder.v      # RV32C → RV32 expander
│   │   ├── alu.v                     # Arithmetic logic unit
│   │   ├── regfile.v                 # 32 × 32-bit register file
│   │   ├── muldiv.v                  # M-extension divider (multiplies run in MEM)
│   │   ├── dsp_unit.v                # Xbrvdsp multiply-accumulate (40-bit accumulator)
│   │   ├── agu.v                     # Xbrvdsp address generators (ar0-ar3)
│   │   ├── loop_unit.v               # Xbrvdsp hardware loop (lc, lp_start)
│   │   ├── zk_unit.v                 # Zba, Zbb, Zbs (B), Zicond and Zbkb, Zbkc, Zbkx, Zknh, Zkne, Zknd (scalar cryptography)
│   │   ├── mq_unit.v                 # ML-KEM arithmetic mod q (two 16-bit lanes; products in MEM)
│   │   ├── mq_finish.v               # mod-q finish: every candidate a ± t − k·q at once, two selects (proven equal to the series form)
│   │   ├── branch_predictor.v        # BTB + direction predictor: BP_KIND 0-4 (static, 1-bit, 2-bit default, gshare, tournament)
│   │   ├── hazard_unit.v             # Forwarding and stall logic
│   │   └── csr.v                     # Machine-mode CSRs
│   ├── cache/
│   │   ├── icache.v                  # 2-way set-associative I-cache
│   │   └── dcache.v                  # 2-way set-associative D-cache (write-through)
│   ├── bus/
│   │   ├── axi_interconnect.v        # 2M → 2S AXI4-Lite arbiter
│   │   ├── axi_sram.v                # AXI4-Lite SRAM slave
│   │   └── axi_periph_bridge.v       # AXI4-Lite → peripheral bridge
│   ├── periph/
│   │   ├── gpio.v                    # GPIO with interrupt support
│   │   ├── uart.v                    # UART TX / RX (8N1)
│   │   ├── timer.v                   # Timer / counter
│   │   ├── secboot_fuse.v            # Secure boot: write-once reference digest, candidate, lock, status
│   │   ├── secboot_gate.v            # Secure boot: instruction-fetch gate until STATUS is BOOTED
│   │   ├── zkr_entropy.v             # Zkr entropy source behind the seed CSR: OPST states, pool, DEAD (see doc/entropy_source.md)
│   │   ├── zkr_health.v              # Repetition-count and adaptive-proportion health tests
│   │   ├── zkr_ro_source.v           # Ring-oscillator source for the FPGA (not simulatable)
│   │   └── zkr_noise_model.v         # Behavioural noise model for simulation only (no entropy)
│   └── brv32p_soc.v                  # SoC top-level
├── tb/
│   └── tb_brv32p_soc.v               # Self-checking Verilog testbench
├── cocotb/
│   ├── test_brv32p_soc.py            # CocoTB test suite
│   └── Makefile
├── firmware/
│   ├── firmware.hex                  # Pre-built firmware image
│   └── gen_firmware.py               # Firmware generation script
├── tests/
│   ├── isa/
│   │   ├── run_isa.sh                # Build and run the ISA tests (+ Spike lockstep)
│   │   ├── tb_isa.v                  # ISA testbench: tohost detection, commit log, pipeline trace, marker cycles, console sink (+console=)
│   │   ├── lockstep.py               # Compare the commit log with Spike's (streamed)
│   │   ├── elf2hex.py                # ELF image → $readmemh hex
│   │   └── env/                      # Bare-metal test environment (riscv_test.h, link.ld)
│   ├── directed/                     # Own tests: FENCE.I, misaligned traps, interrupts, uncached peripherals; zb.S, zcb.S and zicond.S (every B-extension, Zcb and Zicond instruction, written by gen_zb.py and gen_zcb.py from the Python model of the specification)
│   ├── units/                        # cocotb unit benches (ALU, B extension, divider, decoder, RV32C, hazard unit, CSR file, branch predictor), reference models, mutants (test_zb.py: Zba, Zbb, Zbs)
│   ├── formal/                       # riscv-formal wrapper and checks, run_subset.sh; insns_a (A-extension specs), insns_b.txt (the 29 B-extension instructions)
│   ├── random/                       # Constrained-random streams in lockstep with Spike (gen_random.py: plain, AMO, calls and ZB=1 for the bitmanip block)
│   ├── power/                        # Power from simulated activity: ML-KEM polynomial-product workload, SAIF from xsim
│   ├── bench/                        # DSP, crypto, finite-field and ML-KEM benchmarks (C), data generator, ML-KEM model, cycle report
│   │   ├── run_bench.sh              # The kernel benchmarks (dsp.elf): build, run, lockstep, report
│   │   ├── cpi_breakdown.py          # CPI by cause from a pipeline trace (H&P App. C form); sums checked
│   │   ├── cpi_micro.S, run_cpi_micro.sh  # Directed tests: load-use costs 1 bubble, a mispredict 3
│   │   ├── bp_sweep.sh, bp_report.py # Branch predictor sweep (kinds, table sizes, history) and its tables
│   │   ├── cache_sweep.sh, cache_model.py, cache_report.py  # Cache size sweeps in the RTL, the 3-C model (ways, line size), tables and plots
│   │   ├── run_kem_cpi.sh            # The same for ML-KEM-512, through a named pipe
│   │   ├── run_dspcmp.sh             # Xbrvdsp against RV32IM fixed point, soft float (RTL) and an RV32IMF estimate (Spike + model); see doc/dsp_vs_standard.md
│   │   ├── dspcmp.c, dspcmp_float.c, dspcmp.h  # The comparison program: dsp.c's fixed-point kernels and the same filters in float32
│   │   ├── gen_dspcmp.py             # Float32 inputs and bit-exact expected results; SNR of every version against float64
│   │   ├── dspcmp_model.py           # Trace-driven timing model (BRV32P hazards, predictor, write buffer; optional FPU latencies)
│   │   ├── dspcmp_report.py          # Model check against the RTL, the F estimate, SNR, code size, the chart
│   │   ├── sim.sh                    # Build/run the testbench with Icarus or (SIM=verilator) Verilator
│   │   ├── run_kem.sh                # The whole of ML-KEM-512 (kem_main.c), reference and Xbrvdsp builds, three Keccak variants
│   │   ├── keccak.c                  # Keccak-f[1600], SHA3-256/512, SHAKE128/256 in C: 64-bit lanes, or bit-interleaved 32-bit lanes (with Zbkb)
│   │   ├── mlkem_kem.c               # FIPS 203 K-PKE and ML-KEM on either polynomial back end
│   │   ├── mlkem.py, gen_kem.py      # The ML-KEM model (ACVP- and CCTV-checked) and the KEM test case
│   │   ├── kem_report.py             # Cycles per operation and the share in Keccak, from the marker file
│   │   ├── run_ct.sh, ct_main.c      # Constant-time study: one Decaps per simulation, valid and tampered ciphertexts (LEAKY=1: the teaching-aid leaky compare)
│   │   └── ct_cases.py, ct_report.py, ct_plot.py  # Which cases change the recovered message; cycles table (exit 1 if not equal); the histogram figure
│   ├── coremark/                     # EEMBC CoreMark port (see doc/industry_benchmarks.md); the CoreMark sources are fetched, pinned, into build/
│   │   ├── run_coremark.sh           # Fetch, build (OPT=, ITERATIONS=), run, CoreMark/MHz; LOCKSTEP=1: Spike comparison; CPI=1: CPI breakdown
│   │   ├── core_portme.c, core_portme.h, link.ld  # The port: mcycle timing, markers, console sink, exit through tohost, 32 KB layout
│   │   ├── coremark_report.py        # CRC checks, CoreMark/MHz and the EEMBC report line
│   │   └── insn_mix.py               # Calls, returns, jumps, branches, loads, multiplies in a timed window, from a Spike commit log
│   └── embench/                      # Embench IoT 1.0 board and chip configurations (GPL Embench sources are fetched into build/, never copied here)
│       ├── run_embench.sh            # Fetch, build with Embench's build_all.py, speed and size scores with its own scripts, CPI per benchmark
│       ├── config/riscv32/           # chips/brv32p (-O2), chips/brv32p-b (-O2 with Zba, Zbb, Zbs), chips/brv32p-bz (and Zcb, Zicond), chips/brv32p-size (-Os, dummy libraries), boards/brv32p (mcycle triggers, crt0, CPU_MHZ 1)
│       ├── run_brv32p.py, run_one.sh # Embench target module: one benchmark on the testbench, time from mcycle
│       ├── embench_report.py         # Per-benchmark table, geometric mean and SD (speed and size)
│       └── link.ld                   # 64 KB layout, start-up first
├── rtos/                             # FreeRTOS on BRV32P: port (timer tick, DSP state in the context), demo, build and run scripts
│   ├── port/                         # chip-specific header (DSP state), tick and interrupt handler
│   ├── demo/                         # tasks, UART-RX queue, FIR on dmac.lp, software timer; start-up, linker script
│   ├── build.sh, run_rtl.sh, run_qemu.py, compare_uart.py, run_all.sh   # build the ELF; run it on the RTL and on QEMU; compare the UART output
│   └── tb/                           # UART monitor and RX feeder for the testbench
├── fpga/coremark/                    # CoreMark on the board: build.sh (the simulation's port for the UART and 128 KB SRAM), run_board.sh (JTAG load, UART log), logs/ (see doc/industry_benchmarks.md)
├── fpga/kem/                         # ML-KEM-512 key exchange over the UART: board program, host.py, UART-driving testbench (see doc/kem_demo.md)
├── fpga/vsensor/                     # On-die delay-line supply sensor, ring-oscillator cross-check, load-step bench, capture buffer, UART readout, host script (see doc/vsensor.md)
├── board/stft_viewer.py, stft_frame_check.py, stft_frames.py, audio_bench.py   # STFT demo: live USB viewer, frame checker for the capture chain, stream decoder, UMC22 audio test bench (see doc/stft_demo.md)
├── board/sw/stft.c, stft_kernel.h, cqt.h   # STFT demo firmware (plain and Xbrvdsp kernels, CQT)
├── fpga/audio/fw/run_stft.sh, fpga/audio/test/run_stft_e2e.sh, run_stft_cocotb.sh   # STFT demo checks: core vs integer model, board-top end to end, block benches
├── board/soak/                       # Board soak: UART loader ROM, random-program generator, soak.py (Spike comparison, JSONL log), replay.sh, KEM stress program (see doc/board_soak.md)
├── asic/                            # Open-PDK ASIC flow: run_orfs.sh (OpenROAD-flow-scripts in a pinned image, sky130hd/asap7), report_ppa.sh, saif_to_activity.py, report_endpoints.sh + path_families.py (worst slack per register family), results/ per kit (see doc/asic_estimate.md)
├── board/swap_program.tcl, sram_init.py  # Swap a program into a routed board build in about a minute (the SRAM block RAMs' INIT strings; see doc/board_bringup.md)
├── board/harness/harness.py          # In-FPGA test harness client: override switches and buttons, soft reset, hold, snapshot, over the UART or the simulation (see doc/test_harness.md)
├── board/demo/demo.py                # Demo menu: load a bitstream into the board's SRAM, run the host command, PASS/FAIL (D0 D1 D3 D6 D7, seeded bug, soak, STFT; --list, --dry-run, --sim; see doc/demo_runbook.md)
├── board/soak/soak_view.py, demo_bug4.sh   # Live terminal view of a soak JSONL log (or of soak.py as a child); the seeded-bug demo (bug-4 core fails seed 78, fixed core passes)
├── tests/harness/                    # Test harness: unit and board-top benches, run_unit.sh, run_top.sh, test_shared.py (one test, two targets), check_safety.py (see doc/test_harness.md)
├── tests/demo/                       # Self-check of the demo kit: files, scripts and requirement ids exist, every entry dry-runs, the soak view counts a log
├── fpga/secboot/                     # Secure-boot ROM (C, Zknh SHA-256), demo image, run_secboot.sh, board images build_board.sh + vivado_secboot.sh, board/sim_secboot.sh (see doc/secure_boot.md)
├── board/sim_code.sh, tb/tb_nexys_a7_code.v   # directed test of the running-demo code on the 7-segment display (see doc/board_bringup.md)
├── third_party/FreeRTOS-Kernel/      # FreeRTOS-Kernel V11.3.3, verbatim, MIT licence (third_party/FREERTOS_VERSION)
├── tools/spike_xbrvdsp/              # Spike model of the DSP extension, for lockstep
├── tools/spike_patches/              # Patch to Spike (a single hart keeps its LR reservation across the 5000-instruction quantum), build.sh, README
├── scripts/
│   ├── lint.sh                       # Verilator -Wall lint
│   ├── pipeview.py                   # Pipeline trace: check, diagrams, JSON for animation
│   └── lint_waivers.vlt              # The waived rules, each with its reason
├── .github/workflows/ci.yml          # CI on every push: ISA + lockstep + pipeline trace, testbenches, lint, random streams, RTOS
├── .github/workflows/ci-mlkem.yml      # CI: ML-KEM-512 on the core and constant-time Decaps; nightly and when the RTL or tests/bench change
├── .github/workflows/ci-formal.yml      # CI: formal subset and SVA proofs; nightly and when the RTL or tests/formal change
├── doc/
│   ├── BRV32P_Design_Report.md       # Detailed micro-architecture write-up
│   ├── pipeline_trace.md             # The pipeline trace, its checking, and real diagrams
│   ├── branch_prediction.md          # Five branch predictors measured on the benchmarks, with LUT/FF/timing cost
│   ├── cache_sweeps.md               # Cache size, ways and line size, the 3 Cs, AMAT and CPI; where the knee is
│   ├── cpi_breakdown.md              # Where the cycles go: CPI by cause for the benchmarks and ML-KEM-512
│   ├── industry_benchmarks.md        # CoreMark and Embench IoT in RTL simulation: method and conditions, CoreMark/MHz, Embench speed and size, what limits them, sourced comparison
│   ├── secure_boot.md                # Secure boot: a boot ROM measures the image with Zknh, a write-once fuse block compares, a gate stops the fetch; proofs; what it does not protect against
│   ├── dsp_extension.md              # Xbrvdsp: encodings, semantics, micro-architecture
│   ├── dsp_vs_standard.md            # Xbrvdsp against the standard routes: RV32IM fixed point, soft float (measured), RV32IMF (estimated); SNR, code size, area, the P extension
│   ├── b_extension.md                # B: Zba, Zbb, Zbs: implementation, tests, cost, CoreMark and Embench gain
│   ├── zcb_zicond.md                 # Zcb (16-bit byte/half accesses, extensions, not, mul) and Zicond (czero): implementation, tests, cost, gain
│   ├── crypto_extensions.md          # Zbkb/c/x, Zknh, Zkne, Zknd: implementation, tests, SHA-256, AES, CRC-32
│   ├── board_bringup.md              # The Nexys A7 board build: clock, reset, program load, the bring-up ladder, the live VGA dashboard
│   ├── board_soak.md                 # Long randomised runs on the board: the UART loader, programs checked against Spike, interrupts the architecture cannot see, what it cannot catch
│   ├── board_evidence/               # Logs and captures from the board runs (bring-up, ML-KEM, secure boot, constant time, soak extract), with the build that made each
│   ├── test_harness.md               # The in-FPGA test harness: the UART scheme, every register and frame and error, SW15 local/remote, what a user can and cannot do, the permitted differences between simulation and board, builds
│   ├── demo_runbook.md               # Demo runbook: a ten-minute walkthrough on the board (what to say, run and point at, the requirement ids, setup checklist, bitstream builds, failure modes and recovery)
│   ├── kem_demo.md                   # ML-KEM-512 key exchange between the board and a laptop over the UART: the protocol, why it is framed, the cycles (simulation), the run on the board
│   ├── vsensor.md                    # On-die supply sensor and load-step bench (phase 1: built and simulated, no board): design, timing exceptions, power per load level, what is not measured
│   ├── audio_demo.md                 # DSP audio: PDM mic, CIC decimator, FIFO, capped open-drain PWM; plain vs Xbrvdsp FIR cycles per sample (simulation)
│   ├── stft_demo.md                  # Real-time STFT and constant-Q spectrogram of the PDM microphone: requirements, 512-point FFT plain vs Xbrvdsp, 720p VGA waterfall, USB viewer, on-chip test tone, checks, board procedure
│   ├── performance_counters.md       # Zicntr (64-bit cycle/instret and aliases); the Zihpm event counters and the live dashboard
│   ├── rtos.md                       # FreeRTOS on BRV32P: the port, the timer tick, the DSP-state choice and its cost, footprint, measured tick and context-switch cycles, RTL and QEMU runs, Zephyr assessment
│   ├── finite_fields.md              # Finite fields: CRCs, LFSRs, gfmul4, Reed–Solomon
│   ├── lattice_crypto.md             # Arithmetic mod q for ML-KEM: the mq unit, NTT butterflies, test vectors
│   ├── constant_time.md              # Is ML-KEM Decaps constant-time on the core? Measured cycles, the branch it found, a leaky teaching variant
│   ├── entropy_source.md             # The Zkr entropy source: what the `seed` CSR guarantees and leaves to software, ring oscillators on FPGAs, health tests, what the board measurement needs
│   ├── masked_mlkem.md               # First-order masked ML-KEM Decaps: shares, arithmetic-to-boolean decode, masks from `seed`, why pipelines break masking and the share-separation fix, cost, what is not masked, a deliberately broken mask
│   ├── leakage_assessment.md         # Leakage assessment (TVLA) on a simulated power model of the RTL: unmasked, masked (before and after share separation) and broken-mask builds, the transition leak found and fixed, second order, model limits (simulated only)
│   ├── fmax_study.md                 # A 10 ns Fmax measurement on the board's soak build (about 57 MHz) and a plan to raise the clock (a plan, not done)
│   └── asic_estimate.md              # The core as an ASIC on sky130 and ASAP7 (open flow, routed): area, clock, energy per ML-KEM polynomial product from simulated activity
└── README.md
```

---

## Prerequisites

### Simulation (Icarus Verilog)

```
sudo apt install iverilog          # Ubuntu / Debian
# or
brew install icarus-verilog        # macOS
```

Minimum version: **Icarus Verilog 10.1** (for `-g2005` Verilog-2001 mode).

### CocoTB

```
pip install cocotb
```

CocoTB requires a compatible simulator on `PATH` (Icarus Verilog or Verilator).

### Firmware (pre-built hex is provided)

The test program is hand-encoded by a Python script; no compiler is needed:

```
python3 firmware/gen_firmware.py      # writes firmware/firmware.hex
```

---

## Running Tests

### Icarus Verilog

```bash
iverilog -g2005 -o sim_brv32p \
  -I rtl/pkg -I rtl/core \
  rtl/core/*.v \
  rtl/cache/*.v \
  rtl/bus/axi_interconnect.v \
  rtl/bus/axi_sram.v \
  rtl/bus/axi_periph_bridge.v \
  rtl/periph/*.v \
  rtl/brv32p_soc.v \
  tb/tb_brv32p_soc.v

cp firmware/firmware.hex .
vvp sim_brv32p
```

The run ends with `Results: N PASSED, M FAILED` and `ALL TESTS PASSED` only when every check passed.

### CocoTB (cocotb 2.x)

```bash
cd cocotb
cp ../firmware/firmware.hex .
make
```

---

### ISA tests, in lockstep with Spike

```bash
sudo apt install gcc-riscv64-unknown-elf iverilog
tests/isa/run_isa.sh                     # every suite (riscv-tests is cloned on first use)
tests/isa/run_isa.sh rv32ui/add rv32uc/rvc
SPIKE=/path/to/spike tests/isa/run_isa.sh   # also compare each test with Spike
tools/spike_xbrvdsp/build.sh <spike-src> <spike-build>   # Spike's model of the DSP extension, for its tests
```

Each test is assembled with `riscv64-unknown-elf-gcc` and run on the SoC in Icarus. It reports pass or fail by a
store to `tohost`, which the testbench sees on the core's retire trace. With Spike available, the same ELF also
runs on Spike, and `lockstep.py` compares the two commit logs instruction by instruction: pc, encoding, register
write and store. Any difference fails the test and is shown with context.

### Pipeline trace and diagrams

Each ISA test also records a per-cycle pipeline trace: what every stage holds and every stall, flush, forward,
miss, mispredict and trap. `scripts/pipeview.py` rebuilds each instruction's path through the pipeline from it,
checks the rebuild against the RTL on every cycle and against the retire trace (a mismatch fails the test), and
draws pipeline diagrams or exports JSON for animation:

```bash
scripts/pipeview.py diagram tests/isa/build/rv32ui-lw.pipe --dis tests/isa/build/rv32ui-lw.dis --event load-use
```

```
8000019c lw a4,4(a3)                ddddddXMW
800001a0 mv t1,a4                   ffffffDdXMWwwwwwwwwwww     <- one load-use bubble, then forwarded from WB
```

See [doc/pipeline_trace.md](doc/pipeline_trace.md) for the format, the checking method, and real diagrams of
load-use, mispredicts, MUL/DIV, an interrupt and cache misses. [doc/cpi_breakdown.md](doc/cpi_breakdown.md)
charges every lost cycle of the benchmarks to one cause (CPI = 1 + stalls per instruction, per cause);
[doc/branch_prediction.md](doc/branch_prediction.md) compares five branch predictors on them;
[doc/cache_sweeps.md](doc/cache_sweeps.md) sweeps the caches and splits their misses into compulsory, capacity and conflict.

### Lint

```bash
scripts/lint.sh                          # Verilator -Wall; waivers and reasons in scripts/lint_waivers.vlt
```

### DSP benchmarks

```bash
tests/bench/run_bench.sh                 # build, run, check against Spike, report
tests/coremark/run_coremark.sh           # EEMBC CoreMark (SIM=verilator; OPT=, ITERATIONS=, LOCKSTEP=1, CPI=1); see doc/industry_benchmarks.md
tests/embench/run_embench.sh             # Embench IoT 1.0 speed and size scores (Verilator: take a heavy slot); see doc/industry_benchmarks.md
tests/bench/run_dspcmp.sh                # Xbrvdsp against RV32IM fixed point, soft float and an RV32IMF estimate; see doc/dsp_vs_standard.md
tests/bench/run_kem.sh                   # the whole of ML-KEM-512, reference and Xbrvdsp builds (HOST=1: check on the host)
tests/bench/run_ct.sh                    # constant-time Decaps: cycles for valid and tampered ciphertexts; see doc/constant_time.md
tests/bench/run_kem.sh                   # (MASKED=1: the masked Decaps, host test over ACVP vectors with HOST=1; see doc/masked_mlkem.md)
tests/leakage/run_leak.sh <build> <target> <n> <seed>   # leakage windows under Verilator, per-cycle toggle trace (needs a heavy slot); SEP=<n> sets MASK_SEP; tests/leakage/tvla.py, make_report.py; see doc/leakage_assessment.md
tests/leakage/run_decode_check.sh                 # the masked decode (assembly routine) checked on the core for every x in [0, q); tests/leakage/run_vectors_core.sh: masked Decaps over test vectors on the core
tests/run_zkr_tests.sh                  # entropy source unit bench (flow, health tests, a source that dies); see doc/entropy_source.md
tests/formal/run_sva.sh zkr             # SVA proofs: DEAD sticky, seed access rules; see doc/entropy_source.md
tests/formal/run_sva.sh mq_finish       # SVA proof: the mod-q finish equals the series form for every input
tests/power/run_saif.sh                  # switching activity (SAIF, xsim) for Vivado's power estimate; see doc/lattice_crypto.md
tests/power/run_saif_netlist.sh          # the same from the routed netlist (funcsim, xsim), matching 59% of nets; see doc/lattice_crypto.md, Step 5c
```

**Industry-standard benchmarks** (simulation, Verilator, default RV32IMAC build: 8 KB I-cache, 2 KB D-cache; not yet run on the
board; method, per-benchmark table and the causes of the lost cycles in [doc/industry_benchmarks.md](doc/industry_benchmarks.md)):

| Benchmark | Result (simulation) | Conditions |
|---|---|---|
| EEMBC CoreMark 1.0 | 2.66 CoreMark/MHz (3.01 with `-O3 -funroll-loops`; 2.56 and 2.91 before call and return prediction) | GCC 13.2.0 `-O2 -march=rv32imac_zicsr -mabi=ilp32`; CRCs validated, Spike lockstep matches |
| EEMBC CoreMark 1.0, with the B extension | 2.74 CoreMark/MHz (3.13 with `-O3 -funroll-loops`): +3.0% and +4.1% from the compiler using Zba, Zbb and Zbs | GCC 13.2.0 `-O2 -march=rv32imac_zicsr_zba_zbb_zbs -mabi=ilp32`; CRCs validated, Spike lockstep matches ([doc/b_extension.md](doc/b_extension.md)) |
| EEMBC CoreMark 1.0, on the board | 2.73 CoreMark/MHz (3.12 with `-O3 -funroll-loops`) | the B build above on the Nexys A7 at 50 MHz, 2,000 iterations (14.7 s), validated; board measurement ([fpga/coremark/](fpga/coremark/)) |
| Embench IoT 1.0, speed | 0.78 per MHz against the Cortex-M4 reference (geometric SD 1.51; 0.75 before call and return prediction, 0.59 with the earlier 2 KB I-cache) | `-O2`, 19 of 19 benchmarks pass their checks |
| Embench IoT 1.0, speed, with the B extension | 0.81 per MHz (+3.7%; geometric SD 1.53) | the same benchmarks built with `-march=rv32imac_zicsr_zba_zbb_zbs`, 19 of 19 pass |
| With Zcb and Zicond added to the B build | 2.76 and 3.09 CoreMark/MHz; Embench 0.81 (+0.6%); CoreMark `.text` -3.3% | Zcb is a size feature, its speed effect is layout (+1.0% at `-O2`, -1.4% at `-O3 -funroll-loops`); GCC 13.2 emits no Zicond ([doc/zcb_zicond.md](doc/zcb_zicond.md)) |
| Embench IoT 1.0, size | 1.20 relative to the reference (geometric SD 1.17) | `-Os`, dummy libraries |

DSP kernels in plain C (`tests/bench/dsp.c`, `-O2`, RV32IMC), with inputs and expected results generated by
`gen_data.py`: the baseline for the DSP instruction-set extension. Each kernel runs twice, with cold and then warm
caches, between marker instructions; `bench_report.py` measures the cycles between the markers from the pipeline
trace, and gives the cause of every cycle in which nothing retired (`pipeview.lost_cycles` follows each bubble
back to the event that made it).

| Kernel (warm caches) | What it computes | Cycles | Per unit | IPC | Main remaining loss |
|---|---|---|---|---|---|
| `fir` | 16-tap Q15 FIR, 64 outputs, 32-bit accumulator, rounded and saturated | 9,409 | 9.19 per tap | 0.87 | mul-use bubbles, one per tap: 1,024 cycles |
| `energy` | Sum of squares of 256 Q15 samples, 64-bit accumulator | 2,848 | 11.12 per sample | 0.90 | mul-use bubbles: 256 cycles |
| `fir_mac` | The FIR with Xbrvdsp: `mac` per tap, `acc.rdh` to round and saturate | 7,998 | 7.81 per tap | 0.85 | load-use bubbles, one per tap: 1,024 cycles |
| `energy_mac` | The energy with `mac`, read back exactly from the 40-bit accumulator | 1,315 | 5.14 per sample | 0.79 | load-use bubbles: 256 cycles |
| `energy_dmac` | The energy with `dmac`: two samples per instruction from one 32-bit load | 819 | 3.20 per sample | 0.80 | load-use bubbles: 128 cycles |
| `fir_agu` | `fir_mac` with both pointers in address registers: `lh.a`, `lh.a`, `mac` per tap | 7,091 | 6.92 per tap | 0.82 | load-use bubbles, one per tap: 1,024 cycles |
| `fir_agu2` | The same, two taps per iteration, all four loads ahead of the MACs | 5,056 | 4.94 per tap | 0.95 | inner-loop exit mispredicts: 134 cycles |
| `energy_agu` | `energy_dmac` with `lw.a` | 694 | 2.71 per sample | 0.77 | load-use bubbles: 128 cycles |
| `energy_agu2` | The same, four samples per iteration | 426 | 1.66 per sample | 0.95 | I-cache misses: 13 cycles |
| `fir_dmac` | The FIR two taps per `dmac`, all loads aligned words (odd outputs use a shifted copy of the taps) | 3,856 | 3.77 per tap | 0.92 | inner-loop exit mispredicts: 200 cycles |
| `fir_lp` | `fir_dmac` with the inner loop in hardware: four `lw.a`, `dmac`, `dmac.lp` | 3,280 | 3.20 per tap | 0.91 | mispredicts (loop exit, even/odd test): 264 cycles |
| `energy_lp` | `energy_agu2` as a hardware loop: two `lw.a`, `dmac`, `dmac.lp` | 295 | 1.15 per sample | 0.93 | I-cache misses: 13 cycles |
| `biquad` | Two-section Q14 biquad IIR (direct form I), 256 samples, plain C | 15,988 | 31.23 per sample per section | 0.87 | mispredicts: 1,548 cycles |
| `biquad_mac` | The same with `mac`, `msu` and `acc.rdh` | 8,820 | 17.23 per sample per section | 0.88 | mul-use bubbles: 1,024 cycles (each `acc.rdh` waits two cycles for the last `msu`; 7,796 before the multiply-accumulate was pipelined) |
| `mix` | Saturating Q31 add, 256 samples, plain C (`__builtin_add_overflow`) | 5,624 | 21.97 per sample | 0.54 | D-cache waits: 2,054 cycles |
| `mix_sadd` | The same with `sadd` | 4,133 | 16.14 per sample | 0.50 | D-cache waits: 2,054 cycles |
| `fft_bitrev` | 64-point FFT input permutation, plain C (Gold–Rader reverse counter) | 1,203 | 18.80 per point | 0.78 | mispredicts: 214 cycles |
| `fft_bitrev_agu` | The same, loading through an address register in bit-reversed mode | 423 | 6.61 per point | 0.80 | load-use bubbles: 64 cycles |
| `fft_stages` | 64-point complex Q15 FFT, 6 stages of radix-2 butterflies, plain C | 10,510 | 54.74 per butterfly | 0.89 | D-cache waits: 466 cycles |
| `fft_stages_dmac` | The same, each half of the twiddle product one `dmac` against a packed twiddle | 9,107 | 47.43 per butterfly | 0.80 | mul-use bubbles: 768 cycles (`acc.rdh` behind `dmac`); D-cache waits 568; load-use 384 |
| `fft_stages_packed` | The same, then `pk16` packs t and `radd16`/`rsub16` give both outputs, on both halves at once | 6,226 | 32.43 per butterfly | 0.73 | mul-use bubbles: 768 cycles (`acc.rdh` behind `dmac`); load-use 385 |
| `sha256` | SHA-256 of 256 bytes, plain RV32IMC | 26,342 | 102.9 per byte | 0.98 | D-cache waits: 450 cycles |
| `sha256_zk` | The same source built with Zbkb and Zknh (σ/Σ one instruction each) | 14,346 | 56.0 per byte | 0.97 | D-cache waits: 328 cycles |
| `aes128` | AES-128 encryption of 256 bytes, byte-oriented C | 102,827 | 401.7 per byte | 0.91 | mispredicts: 4,592 cycles |
| `aes128_ttable` | The same with one 1 KB T-table (the usual fast software form) | 21,110 | 82.5 per byte | 0.93 | D-cache waits: 1,300 cycles |
| `aes128_zk` | The same with Zkne: 16 `aes32esmi` per round | 5,031 | 19.6 per byte | 0.97 | — |
| `crc32_table` | zlib's CRC-32 of 256 bytes, table-driven C (1 KB table) | 2,834 | 11.1 per byte | 0.91 | load-use bubbles: 256 cycles |
| `crc32_clmul` | The same a word at a time: Barrett reduction by `clmul`/`clmulh` (Zbkc) | 681 | 2.7 per byte | 0.97 | I-cache misses: 13 cycles |
| `crc32_bitwise` | The same CRC-32 with no table: eight shift-and-XOR steps per byte | 16,173 | 63.2 per byte | 0.97 | mispredicts: 518 cycles |
| `crc32c_table` / `crc32c_clmul` | CRC-32C (Castagnoli), table-driven C, then the same Zbkc loop with two other constants | 2,850 / 681 | 11.1 / 2.7 per byte | 0.90 / 0.97 | load-use bubbles: 256 cycles / — |
| `crc16_table` / `crc16_clmul` | CRC-16/XMODEM (512-byte table), then one Zbkc routine for any CRC up to 32 bits, MSB first | 2,851 / 630 | 11.1 / 2.5 per byte | 0.99 / 0.95 | — |
| `crc8_table` / `crc8_clmul` | CRC-8/SMBUS (256-byte table), then the same Zbkc routine | 1,582 / 644 | 6.2 / 2.5 per byte | 0.98 / 0.93 | — |
| `lfsr_bitwise` | 32-bit Galois LFSR random numbers, 64 words, each 32 steps on, a step at a time | 12,718 | 198.7 per word | 0.99 | mispredicts: 134 cycles |
| `lfsr_table` | The same a byte (8 steps) at a time, one 1 KB table | 2,695 | 42.1 per word | 0.86 | straddle fetches: 192 cycles |
| `lfsr_clmul` | The same 32 steps at a time: the CRC's reduction with no data (Zbkc) | 419 | 6.55 per word | 0.95 | I-cache misses: 13 cycles |
| `xorshift32` | Marsaglia's xorshift32, for comparison | 620 | 9.69 per word | 0.95 | — |
| `lfsr_jump` / `lfsr_jump_clmul` | The LFSR state 1,000,000 steps on: x^N mod P by square and multiply, plain C then Zbkc | 9,861 / 289 | the same, per jump | 0.99 / 0.88 | — |
| `rs_syndromes` | Reed–Solomon RS(255,223): the 32 syndromes of a received word, Horner's rule with exp/log tables | 90,848 | 356 per byte | 0.90 | load-use bubbles: 8,097 cycles |
| `rs_syndromes_gf` | The same four syndromes per word: `gfmul4` by (α^j..α^(j+3)), then the byte added to every lane | 6,246 | 24.5 per byte | 0.95 | load-use bubbles: 255 cycles |
| `rs_chien` | Chien search for the 16 roots of the error locator, terms stepped in the log domain | 50,954 | 200 per point | 0.89 | load-use bubbles: 4,080 cycles |
| `rs_chien_gf` | The same, the 16 terms in four words, one `gfmul4` per word per point | 4,501 | 17.6 per point | 0.99 | mispredicts: 42 cycles |
| `aes_invmix` | AES InvMixColumns of 256 bytes, the fast constant-time C (four bytes per xtime) | 3,247 | 12.7 per byte | 0.99 | I-cache misses: 26 cycles |
| `aes_invmix_gf` | The same as FIPS-197's matrix: four `gfmul4` per column, by 14, 11, 13 and 9 | 1,143 | 4.5 per byte | 0.92 | load-use bubbles: 64 cycles |
| `mlkem_ntt` | ML-KEM's forward NTT (7 layers, 896 butterflies mod 3329), pq-crystals' reference C | 23,965 | 26.8 per butterfly | 0.84 | mul-use bubbles: 2,304 cycles |
| `mlkem_ntt_ct` | The same, two coefficients per word, `ctadd2`/`ctsub2`: two instructions per two butterflies | 7,055 | 7.9 per butterfly | 0.66 | D-cache waits: 2,165 cycles |
| `mlkem_ntt_ct2` | The same, two layers per pass, each step scheduled by hand | 4,041 | 4.5 per butterfly | 0.66 | D-cache waits: 1,238 cycles |
| `mlkem_invntt` / `mlkem_invntt_x2` | The inverse NTT: the reference C, then `gsmul2`/`mqadd2` two layers per pass | 34,600 / 4,553 | 38.6 / 5.1 per butterfly | 0.80 / 0.58 | mul-use bubbles: 5,248 cycles / D-cache waits: 1,374 cycles, `gsmul2`'s second MEM cycle 448 |
| `mlkem_basemul` / `mlkem_basemul_x` | The 128 products of degree-one polynomials: the reference, then `mqmul2`, `ctadd2`, `mqadd2` | 11,808 / 3,602 | 92.2 / 28.1 per pair | 0.69 / 0.56 | mul-use bubbles: 1,792 cycles / D-cache waits: 1,299 cycles |
| `mlkem_polymul` / `mlkem_polymul_x` | A whole product a·b in ML-KEM's ring: two NTTs, basemul, the inverse NTT | 94,814 / 15,555 | the same, per product | 0.80 / 0.65 | mul-use bubbles: 11,648 cycles / D-cache waits: 4,467 cycles (15,849 and 4,550 with the 2 KB I-cache) |

The extension removes the 64-bit carry chain from the energy kernel (3.5× with `dmac`) and the multiply, add
and saturation code from the FIR. With `mac` alone the FIR gains 15%, because GCC puts each load directly
before the `mac` that uses it, costing a load-use bubble per tap. The address generators (step 2) remove the
pointer increments; written two taps per iteration, with the loads ahead of the MACs, the FIR runs at 4.94
cycles per tap and the energy at 1.66 per sample (6.7× the plain C). With two taps per `dmac` the FIR reaches
3.77 per tap (2.4×); odd outputs, whose sample pairs are not aligned, start a sample early against a copy of
the coefficients shifted by one ([doc/dsp_extension.md](doc/dsp_extension.md), step 3). The hardware loop
(step 4) folds the loop-back into the body's last `dmac`, predicted like a branch: the FIR reaches 3.20 cycles
per tap (2.9×) and the energy 1.15 per sample (9.7×). The biquad runs 1.8× faster with `mac`/`msu`/`acc.rdh` (step 5a; 2.0× before the multiply-accumulate was
pipelined for the clock rate, after which each `acc.rdh` waits two cycles for the update before it);
the saturating mix gains less because it is memory-bound (its three arrays conflict in the D-cache). The FFT
(step 5b) gains about 1.8× (2.05× before that pipelining): bit-reversed addressing cuts its permutation by about 2.9×, `dmac` against packed twiddles
computes each half of the twiddle product in one instruction, and packed halving adds and subtracts (step 5c)
make each butterfly output one instruction. SHA-256 with the ratified Zbkb and Zknh runs 1.8× faster, and
AES-128 with Zkne 4.2× faster than T-table C, and CRC-32 by carry-less multiply (Zbkc) 4.2× faster than
table-driven C ([doc/crypto_extensions.md](doc/crypto_extensions.md)). Carry-less multiply is general
polynomial arithmetic over GF(2) ([doc/finite_fields.md](doc/finite_fields.md)): one three-instruction loop
computes every CRC up to 32 bits, only its two constants changing (CRC-32C, CRC-16 and CRC-8 at 2.5 to 2.7 cycles
per byte against 6.1 to 11.2 for their tables), steps an LFSR 32 bits at a time (29× a step at a time, and
faster than xorshift32), and jumps it a million steps ahead in 289 cycles (34× the plain C). Xbrvdsp's packed GF(2⁸) multiply,
`gfmul4` (four byte lanes, the field's polynomial programmable), takes the Reed–Solomon syndromes 14.5× and the
Chien search 11.3× faster than exp/log tables, and AES InvMixColumns 2.8× faster than packed C. Xbrvdsp's
packed arithmetic mod q ([doc/lattice_crypto.md](doc/lattice_crypto.md)), two 16-bit lanes with Montgomery
multiplication and Cooley–Tukey and Gentleman–Sande butterfly instructions, takes ML-KEM's NTT 5.9×, its
inverse 7.6× and a whole product of two polynomials 5.98× faster than pq-crystals' reference C; once the
arithmetic is one instruction per butterfly pair, the write-through D-cache's stores set the pace, and merging
two NTT layers per pass halves them. The ML-KEM model the expected values come from passes NIST's ACVP vectors
and C2SP CCTV's accumulated test vectors. The benchmark
also checks Zkt's promise of data-independent timing, running each kernel on two inputs through the same code:
the Zkne AES takes 5,018 cycles on both keys and plaintexts and the `gfmul4` syndromes 6,221 on both received
words, while the T-table AES (21,018 and 20,940) and the log-table syndromes (89,847 and 88,489, whose zero
test branches on the data) do not. Memory-bound kernels move by a few percent when the data layout
changes (an added array shifts the D-cache conflicts); the table is from the latest build. The benchmarks are compiled with
`-falign-loops=4`, so that no loop starts with a 32-bit instruction at 2 mod 4, which costs a fetch bubble
on every jump back.

**The whole of ML-KEM-512** (`tests/bench/run_kem.sh`): FIPS 203's KeyGen, Encaps and Decaps in C
(`mlkem_kem.c`, with Keccak in `keccak.c`), built over the reference arithmetic and over the Xbrvdsp kernels,
each run on the core in lockstep with Spike and checked byte for byte against the model, including the
implicit-rejection key for a tampered ciphertext ([doc/lattice_crypto.md](doc/lattice_crypto.md), step 4):

| Operation | Reference | Xbrvdsp | Speed-up | Keccak's share with Xbrvdsp |
|---|---|---|---|---|
| KeyGen | 777,812 | 636,533 | 1.22× | 68% |
| Encaps | 898,164 | 677,959 | 1.32× | 61% |
| Decaps | 1,075,374 | 761,315 | 1.41× | 55% |

These use the fastest Keccak-f[1600]: bit-interleaved 32-bit lanes with Zbkb (`rori`, `andn`, `zip`/`unzip`),
15,970 cycles a permutation (15,934 in the reference build) against 39,174 for 64-bit lanes in plain C (29,258 for
interleaved lanes without Zbkb; both measured with the 2 KB I-cache). The whole of ML-KEM-512 takes 2,835,898 cycles with Xbrvdsp (3,825,685 for the reference arithmetic; simulation, 3 Dec 2026, with call and return prediction and the 8 KB I-cache; 2,840,519 and 3,849,641 before call and return prediction). With the 2 KB I-cache the same build took 2,982,301, 2.15× faster than the original reference
build (6,406,500, plain-C Keccak, also 2 KB); the arithmetic mod q alone gave 1.19× while Keccak took three quarters of the time
([details](doc/lattice_crypto.md#step-6-a-faster-keccak)).

**Multiply in MEM.** The plain-C kernels pay one mul-use bubble per multiply, because their loops use each
product in the very next instruction and have nothing to put between. Before the multiply moved to MEM they took
8,308 and 2,591 cycles, and 9,331 and 2,847 after (both built before `-falign-loops`). In time, at each design's Fmax (58.8 then 65.7 MHz), the C FIR is unchanged (141.3 to
142.0 µs), the C energy 1.7% faster, and everything without a dependent multiply, including the Xbrvdsp kernels
(whose MAC unit stays in EX), 11.7% faster.

The plain-C numbers before that are after the early-straddle fetch change (below). Before it, the same kernels took 9,462 and 3,376 cycles
(9.24 per tap, 13.19 per sample), and the main loss in both was fetch: a 32-bit instruction that starts in the
upper half of a word cost a bubble while fetch read the next word (1,220 and 772 cycles).

**Early straddle.** When the next instruction in sequence starts in the upper half of the word fetch has just
read (after a compressed instruction in the lower half, or after a straddling instruction that ended in that
word) and is 32 bits long, fetch now keeps that half at once and reads the following word next, so no bubble is
needed. It changes only the aligner's `straddle` and `half_buf` registers, not the next-PC path. Effect: FIR
−12%, energy −23%; the ISA suites assembled with C −5 to −6%, the uncompressed ones unchanged. One test,
`rv32ui-c/ld_st`, is 2% slower (4,450 to 4,537 cycles): fetch now reaches new lines sooner, and its I-cache fills
collide more often with that test's stores on the shared AXI-Lite bus.

The FIR's inner loop is 7 instructions per tap (two loads, two pointer increments, `mul`, `add`, `bne`), and the
energy loop 9 per sample: a 64-bit sum on RV32 needs a carry chain. A multiply-accumulate into a wide
accumulator, post-increment loads and a zero-overhead loop would remove most of them.

## Verification status

Verification asks whether the core meets its specification ([doc/specification.md](doc/specification.md)); validation asks whether the specification, and the checks, serve the goals. Requirements may be drafted by agents; the owner validates each against the goals and gives it a measurable acceptance criterion before each round of building. The work is iterative, not one pass: specify, build, verify, validate, then again, with each round's evidence sharpening the requirements and the checks for the next (the [revision history](doc/specification.md#revision-history) records each change). The checks are validated too: RTL mutants show the directed tests catch removed behaviour (per extension; the full list is open as REQ-VER-4), the board's cycle count equal to the simulation's shows the simulated figures describe the board, a bug found on the board and missed by the tests became a directed test, and when Spike and the core disagreed the reference was examined as well as the core.

| Suite | What it covers | Result |
|---|---|---|
| riscv-tests `rv32ui`, `rv32um`, `rv32uc` | Every RV32I, M and C instruction, with bypass and hazard cases | all pass |
| riscv-tests `rv32uzba`, `rv32uzbb`, `rv32uzbs`, `rv32uzicond` | The 29 instructions of the B extension (Zba, Zbb, Zbs) and Zicond's two, each assembled for its extension, in lockstep with Spike; the directed `zb.S`, `zcb.S` and `zicond.S` cover every instruction of B, Zcb and Zicond | all pass |
| The same `rv32ui`/`rv32um` sources assembled **with C** | Mixed 16/32-bit code: 32-bit instructions straddling words, branches sharing a word | all pass |
| Directed (`tests/directed`) | The DSP extension (every instruction, rounding, saturation, 40-bit wrap and readback; a MAC interrupted in EX leaves the accumulator untouched; the address generators' strides, extension, readback and precise misaligned traps, and interrupted `lw.a` loops; `sadd`/`ssub` at and across both limits; `radd16`/`rsub16`/`pk16` at the extremes; bit-reversed addressing (8, 4 and 1024 points, and the wrap); hardware loops of 0 to many passes, one-instruction bodies, branches and compressed code in the body, save and restore around an inner loop, and interrupts at the loop end; the packed GF(2⁸) multiply in two fields and a polynomial with bit 7 set, `gf.cfg` straight before its use, and a `gf.cfg` behind a trapping load; arithmetic mod q, every instruction, with ML-KEM's and Falcon's q, `mq.zeta` and `mq.cfg` straight before their use, `mqmul2`'s second MEM cycle with a load miss and a dependent instruction behind it, and `mq.cfg`/`mq.zeta` behind trapping loads); Zbkb, Zbkc, Zbkx, Zknh, Zkne and Zknd, every instruction (AES with every byte select, carry-less products at the edges, permutes with out-of-range indexes) against Python and Spike, with forwarding; a multiply's or a CSR instruction's result used by the next instruction in every role (rs1, rs2, branch, store data, load address, JALR target, MAC operand, the next multiply or CSR instruction); FENCE.I on cached code, and in the cycle an I-cache fill completes; a divide that the predictor takes for a taken branch (`btb_alias_div`, found by the board soak); calls and returns that the BTB and the return-address stack predict, nested past the stack, around ECALL/MRET, with mispredicts on a full stack, compressed and x5-linked, and inside hardware loops (`ras_calls`, `dsp_ras_loop`; `ras_events` counts the prediction events); misaligned-access traps; WFI as a no-op, and illegal-instruction traps for unimplemented CSRs and writes to read-only CSRs (`csr_illegal`); the Zkr `seed` CSR (states, consuming a read, a dead source, read-only accesses trapping); timer interrupts (cause, and nothing lost or run twice); peripheral loads and stores bypass the D-cache (the timer count read twice, back to back, after a store, and in bytes and halves) | all pass |
| Lockstep with Spike | Every ISA and directed test except `timer_irq`, `dsp_irq` and `periph_uncached` (Spike has no timer; all three check themselves), compared instruction by instruction; tests of the DSP extension use its Spike model (`tools/spike_xbrvdsp`) | all match |
| Pipeline trace | Every ISA and directed test: the rebuilt pipeline matches the RTL's stage registers every cycle, and its retirements match the retire trace | all check |
| SoC testbench + cocotb | Directed SoC program: GPIO, UART byte, caches, predictor training, ECALL | 30/30, 14/14 |
| cocotb unit benches and pyuvm D-cache environment (V3) | ALU, B extension, divider, decoder, RV32C, hazard unit, CSR file, branch predictor against Python models; the D-cache and AXI fabric under random, eviction-storm and peripheral-bypass sequences | 15/15 and 22/22 (4 and 64 sets), 349/376 coverage bins |
| ML-KEM-512 on the core (`tests/bench/run_kem.sh`) | KeyGen, Encaps, Decaps and a rejected Decaps, reference and Xbrvdsp builds, each in lockstep with Spike and checked byte for byte against the ACVP-checked model | both match |
| Verilator lint | `-Wall`, with four documented waivers | clean |

That is 109 applicable upstream ISA tests (rv32ui, rv32um and rv32uc, built without and with C; the rv32ua runs of the A extension, the 29 B-extension tests and the directed tests are counted separately in their own rows and in [doc/a_extension.md](doc/a_extension.md), [doc/b_extension.md](doc/b_extension.md)); the whole of `run_isa.sh` is 185 of 185 passing, with three not applicable. Three upstream tests are listed as not applicable, with reasons in
`run_isa.sh`: `ma_data` twice (needs hardware misaligned access; this core traps, as the spec allows) and
`fence_i` assembled with C (it overwrites compressed code). Spike behaves identically on all three. The directed
tests were checked against mutants of the RTL with the behaviour removed, and each mutant fails (a statement from the build session: the mutant list and its log are not in this repository, so REQ-VER-4 is marked Partly met).

**Formal** (V1 of the verification track, [`doc/verification/01-formal.md`](doc/verification/01-formal.md)): riscv-formal
on an RVFI port (`rtl/pkg/brv32p_rvfi.vh`, formal builds only), plus proofs of the AXI fabric and the D-cache with sby.
`tests/formal/run_subset.sh` is the one command; CI runs it on every pull request. Every `fmax-*` pull request must pass it.
**Random streams and coverage** (V2, [`doc/verification/02-random-and-coverage.md`](doc/verification/02-random-and-coverage.md)):
`tests/random/run_random.sh` runs generated programs in lockstep with Spike (CI runs 40 seeds of each of nine variants per pull request: plain, AMO and calls, each of them with the B extension's bitmanip block, and each of those with the Zcb and Zicond block; a
larger batch nightly); the Rust crate `tools/covtrace` reports functional coverage per source from the pipeline traces.
**Unit benches and the D-cache environment** (V3, [`doc/verification/03-cocotb-pyuvm.md`](doc/verification/03-cocotb-pyuvm.md)):
`tests/units/run_units.py` runs cocotb benches for the ALU, the B extension, divider, decoder (with the extension encodings), RV32C
expander, hazard unit, CSR file and branch predictor (with the return-address stack) against Python models, with Hypothesis stimulus and coverage bins;
`tests/pyuvm/run_dcache.py` runs a pyuvm environment around the D-cache and the AXI fabric (flat-memory scoreboard,
replacement-policy model, 56 coverage bins, eviction under load with slow memory and the core holding MEM);
`tests/units/mutate.py` seeds 218 faults to show the benches can fail (211 of them are caught; the other seven change nothing the block's pins show). CI runs the benches on every
change under `rtl/`; a nightly workflow runs the mutation check and keeps the numbers for the site. The test plan with
its sign-off table is [`doc/verification/testplan.md`](doc/verification/testplan.md).

**UVM environment** (V4, [`doc/verification/04-uvm.md`](doc/verification/04-uvm.md)): `tests/uvm/run_uvm.sh` runs a UVM 1.2 bench
around the whole SoC in Vivado xsim, with random memory wait states, a timer, external and nested interrupt agent, a scoreboard against
Spike and functional coverage (56 runs pass; local only, CI has no Vivado; logs in `tests/uvm/logs/`).
What each layer proves and does not: [`doc/verification/README.md`](doc/verification/README.md).

**Not yet covered:**
- external interrupts other than the UART receive line (that one runs in the RTOS demo, [doc/rtos.md](doc/rtos.md): RTL and QEMU; the GPIO's is untested);
- nested interrupts in software (the FreeRTOS port does not nest, doc/rtos.md; the UVM bench's handlers do, one level, external inside timer).

## Bugs found and fixed

The core was reviewed in two passes in October 2026. Each fix is its own commit, with the failing test first
where possible.

**Pass 1: making the directed testbench honest.** The original testbench printed `ALL TESTS PASSED` while
hiding failures.

| Bug | Symptom | Root cause |
|---|---|---|
| Redirect during a memory stall | JAL lost its link write and its jump | A mispredict flushed ID/EX while EX/MEM and the PC were held; traps, MRET, predictor updates and CSR writes also repeated on every stalled cycle |
| AUIPC | Returned a register value | `pc + imm` computed but never selected |
| Imprecise traps | The instruction after ECALL executed | `flush_mem` never driven |
| Firmware | GPIO stayed 0; data overwrote code | JALR patched at the wrong index; data aliased onto the program |

**Pass 2: ISA tests, then lockstep with Spike.** The first run passed 5 of 51 tests.

| Bug | Symptom | Root cause |
|---|---|---|
| No WB→ID bypass | 38 of 51 tests failed | A register read in ID while its producer wrote back in WB got the old value |
| Divider | Every DIV/REM wrong | The restoring step subtracted from the wrong bit window and ran 33 steps; `busy` rose a cycle late, so the divide left EX with 0; a stall could lose the result |
| Load-use bubble during a stall | A load vanished | The bubble's flush was not gated by the memory stall |
| RVC fetch | Compressed code ran garbage | No alignment: the high half of a word was never selected, and straddling 32-bit instructions never assembled |
| Predictor aliasing | Infinite loop in C-assembled code | BHT/BTB ignored pc[1], so a branch's entry hit the instruction beside it, and a predicted-taken non-branch was never corrected |
| CSR write data | `csrw mtvec, t0` wrote 2·t0 | The ALU added a register named by the CSR address bits |
| CSR immediates | `csrsi mstatus, 8` did nothing | zimm taken from the rd field |
| CSR forwarding | The instruction after `csrr` saw 0 | MEM forwarded the EX result, not the CSR value |
| `mepc` alignment | MRET returned 2 bytes early | `mepc` forced to 4-byte alignment despite C |
| Misaligned access | Silently wrong data | No check; it now traps (cause 4 or 6, with mtval) |
| FENCE.I | Stale code ran after a patch | Decoded as a no-op; it now invalidates the I-cache |
| Illegal compressed instructions | 0x0000 executed | `illegal_c` computed but never used |
| Interrupt cause | Timer interrupts reported as external | mcause hard-wired to 11 |
| Interrupt precision, `minstret` | An interrupted instruction could run twice; `minstret` counted wrongly | No per-stage valid bits; fixed with valid bits and a retire port |
| Branch prediction never helped a taken branch | A 2-instruction loop took 4 cycles per iteration | The mispredict check compared a taken branch's target with pc + 4, not with the predicted target, so every correctly predicted taken branch was flushed. Fixed: loops run at 1 IPC; the timer test needs 27% fewer cycles |

**Found later**, reviewing the I-cache after the pipeline trace showed how fetch misses behave; confirmed by a
new directed test, with the failing run's pipeline diagram in [doc/pipeline_trace.md](doc/pipeline_trace.md):

| Bug | Symptom | Root cause |
|---|---|---|
| FENCE.I lost during an I-cache fill | Stale code ran after a patch, when the instruction after the fence started an uncached line | FENCE.I in EX waits out the fetch miss and acts in the cycle the filled word is delivered; the I-cache ignored `invalidate` in that state. Test `directed/fence_i_fill` |

**Found while writing a QEMU model of the SoC**, by reading the D-cache against the peripheral register maps:

| Bug | Symptom | Root cause |
|---|---|---|
| Peripheral registers were cached | Reading the timer count twice returned the same value; a line fill also read the neighbouring registers, and over the UART that cleared `rx_valid` | The D-cache treated the peripheral window like SRAM. Now addresses with bits [31:28] = `0x2` bypass it: a load is one word read on the bus, a store goes to the write buffer, and neither allocates a line. A finished uncached access is also not repeated while the instruction is held in MEM by a fetch stall (new core output `dmem_hold`). Test `directed/periph_uncached` fails at case 2 on the old cache |

**Found by formal verification** (V1, [doc/verification/01-formal.md](doc/verification/01-formal.md)), each with the check that found it:

| Bug | Symptom | Root cause |
|---|---|---|
| `lp.sets` with an odd register value | Execution continued at an odd pc, with no trap. riscv-formal `insn_beq`, `insn_bne`, `insn_blt`, `insn_bge`, `insn_bltu`, `insn_bgeu` failed at depth 12 (`rvfi_insn_check.sv:198`, `spec_trap == trap`: the reported pc was `0xfffffcbd`) | The hardware loop's start address was loaded from the register as it came, while JALR and `mepc` drop bit 0 (IALIGN = 16). Now bit 0 is dropped |
| AXI fabric kept VALID high after the handshake | AW and W were offered again after the slave accepted them, and the next read's AR was offered to the slave during the previous read's R beat, then dropped before READY. The in-repo slaves ignore both, so no test failed; a generic AXI slave would see a second write and a withdrawn read. `tests/formal/sva/axi_fabric_props.sv`, bmc, step 4 | The fabric held `awvalid`/`wvalid` at 1 for the whole write state and passed `m*_arvalid` through during the response. Now each beat is offered until its handshake and not again (`ar_sent`, `aw_sent`, `w_sent`) |

**Found by random instruction streams** (V2, [doc/verification/02-random-and-coverage.md](doc/verification/02-random-and-coverage.md)), with the seed:

| Bug | Symptom | Root cause |
|---|---|---|
| A CSR write immediately before `mret` was lost | Seed 1: a trap handler doing `csrw mepc, x; mret` returned to the old `mepc`, trapped again, and looped for ever; Spike returned to the new one. `tests/directed/csrw_mret.S` fails on the old core | The CSR file's priority chain (trap, else `mret`, else CSR write) dropped the write when `mret` was in EX in the same cycle as the write in MEM. Now both take effect and `mepc_out` forwards the value being written |

**Found by the unit benches** (V3, [PR #56](https://github.com/BrendanJamesLynskey/BRV32P_RISCV_Core/pull/56)): two differences from the specification, now fixed on branch `rvc-mpp-compliance`.

| Bug | Symptom | Root cause |
|---|---|---|
| Reserved compressed encodings did not trap | 1,633 of the 49,152 16-bit encodings that the RV32C tables reserve (1,536 shift forms with shamt[5] = 1, `c.lwsp` with rd = x0, `c.lui` with a zero immediate, `c.addi16sp` with a zero immediate, `c.jr` with rs1 = x0) ran as a nop or a defined instruction; Spike raises illegal instruction (mcause 2). The V3 bench counted 1,632: it left out `c.lui x0, 0`, which Spike also traps. `tests/rvc_reserved/run_rvc_reserved.sh` shows 1,633 mismatches on the old decoder and none now; `tests/directed/rvc_reserved.S` fails on the old core | `compressed_decoder.v` expanded every encoding in a quadrant's case arm and flagged only the arms it had no expansion for. Now each reserved form sets `illegal_c`; HINTs (`rd = x0` forms, shamt = 0 forms) stay legal no-ops. Others missed it because Spike lockstep never executes a reserved encoding: compilers and the random generators draw only valid compressed instructions. The V3 bench is the first check that walked all of them |
| `mstatus.MPP` read 0 | On a machine-mode-only hart `MPP` is WARL and hardwired to `0b11`; the core read 0 (Spike's default `--priv=msu` has the opposite reset value, so no lockstep run compared them). `tests/directed/mstatus_mpp.S` fails on the old core | `csr.v` masked `mstatus` to MIE and MPIE. Now `MPP` reads `0b11` whatever is written, after a trap and after `mret`. No test read `MPP`: the existing CSR tests wrote it (`csrw mstatus, 0x1880`) but never read it back. Every Spike run in the repository now uses `--priv=m` so the reference agrees |
| `WFI` and unimplemented CSRs | Found in a review of missing standard features, not by a failing test: `WFI` decoded as illegal, and a CSR access to an address the core does not implement read 0 and ignored the write, where the privileged specification makes it an illegal-instruction trap (a write to a read-only CSR, such as `cycle` or `mhartid`, is one too). Spike agrees on both (its `WFI` stalls until `mip & mie` is non-zero; the core retires it as a no-op, which the specification allows). `tests/directed/csr_illegal.S` fails on the old core at its first case | `decoder.v` knew only `ECALL`, `EBREAK` and `MRET` in the funct3 = 0 SYSTEM group, and passed every CSR address on to `csr.v`, whose `default` returned 0. Now the decoder holds the list of implemented addresses and flags the rest, and a CSR write to a read-only address, as illegal (CSR access and register write suppressed, as for `seed`); `mvendorid`, `marchid`, `mimpid`, `mconfigptr` and `mstatush` read 0 so that the mandatory ones exist. SYSTEM with funct3 = 4 (reserved) is illegal too. Spike implements some CSRs the core does not (`pmpcfg0`, `tselect`, `tdata1`, `mhpmcounter17` to 31): the directed test avoids them and lockstep masks `marchid` (Spike reports 5, the core 0) |

For both fixes the mtval of an illegal instruction is still 0 in this core; Spike reports the encoding. Lockstep does not compare CSRs, and
`tests/directed/rvc_reserved.S` does not read `mtval`.

**Found while reworking the performance counters for Fmax** (step 1a of [doc/fmax_study.md](doc/fmax_study.md), checking that a counter read was exact; fixed in [doc/performance_counters.md](doc/performance_counters.md), step 4):

| Bug | Symptom | Root cause |
|---|---|---|
| Every CSR instruction wrote the CSR back, including a plain `csrr` | A read of `mcycle` lost one cycle, a read of `minstret` lost the instruction retiring that cycle, and a `csrr` of a counter's low half in the cycle it wrapped carried into the high half without wrapping the low half (the high half then read one too high). `tests/directed/csr_counters_exact.S` pins the exact reads | `csr_en` did not tell a read from a write: CSRRS/CSRRC with rs1 = x0 and CSRRSI/CSRRCI with a zero immediate, which the privileged specification says must not write, took the write path. Spike lockstep masks counter reads, so no comparison saw it. The decoder now gives those forms a no-write op and `csr.v` writes only on a write op |

The test harness had bugs of its own, also fixed:
- image paths over 128 characters were truncated, and the run continued on an all-NOP memory;
- the final `tohost` store was missing from the trace.

## How this was built

This core was first written quickly with AI assistance (Feb–Mar 2026). In October 2026 I reviewed it line by line
and rebuilt its verification. That review found the bugs listed above, each fixed in its own commit.

## Design Notes

### Hazard handling

Load-use, mul-use and csr-use hazards insert a single bubble between the load, multiply or CSR instruction and
its consumer: all three produce their result in MEM, too late to forward from MEM into EX, so the consumer takes
it from WB. Other RAW hazards are resolved by
forwarding from EX/MEM and MEM/WB into EX, and by a write-through bypass in the register file (a read in ID sees a
same-cycle write in WB). A CSR instruction's result is read in MEM and reaches a dependent instruction from WB. Flushes and
redirects act only on a cycle when the pipeline advances.

### Instruction fetch and RV32C

Memory returns aligned words. The IF stage picks the halfword at `pc[1]`. A 32-bit instruction that starts in the
high half of a word is kept for a cycle, joined with the low half of the next word, and sent on (a bubble goes to
ID meanwhile).

### Branch prediction

The BHT uses a 2-bit saturating counter per entry; the BHT and BTB are indexed and tagged by halfword address
(`pc[31:1]`). The BTB caches the resolved target of taken branches and of jumps: a JAL, or a JALR that is not a
return, is predicted taken to its last target. A return-address stack (4 entries; `BP_RAS_DEFAULT`) is pushed by
calls and popped by returns, following the hint table of the unprivileged specification (x1 and x5 are link
registers), and is restored from a committed copy on every redirect
([doc/branch_prediction.md](doc/branch_prediction.md#jumps-calls-and-returns)). A misprediction, including a taken prediction for an instruction
that turns out not to be a branch, flushes the younger instructions in the front end (3-cycle penalty).

### Cache coherence

The D-cache uses a **write-through, write-allocate** policy (a store miss fills the line, then writes it), so memory is always up to date. The peripheral window (bits [31:28] = `0x2`) is not cached at all. FENCE.I invalidates
the I-cache and refetches the next instruction, which makes code written by stores visible.

### AXI4-Lite interconnect

A single arbiter in `axi_interconnect.v` serves one master at a time: the D-cache (master 1) is granted ahead of the I-cache (master 0) when both request. Outstanding transactions are single-beat only (no bursts).

---

## Known Limitations

- No virtual memory or privilege levels below Machine mode
- UART baud rate resets to the `CLK_DIV_RESET` parameter of `uart.v` (867, 115200 baud at 100 MHz) and software can change it through the `CLK_DIV` register
- `WFI` executes as a no-op (the privileged specification allows that): it does not stall the core until an interrupt, so an idle loop around it still burns cycles and power (see [doc/rtos.md](doc/rtos.md))
- The return-address stack has 4 entries: calls nested deeper mispredict the outer returns; the BTB (64 entries, shared by branches and jumps) is too small for programs with very large code such as Embench's `nsichneu`
- A CSR access to an address the core does not implement (`time`, `mcounteren`, PMP, debug triggers, `mhpmcounter17` and up, the supervisor CSRs) raises illegal instruction (mcause 2, `mtval` 0), as does a write to a read-only CSR (address bits [11:10] = `0b11`, such as `mhartid` and the user counter aliases)
- No DMA engine; peripheral access is polled or interrupt-driven
- Misaligned loads and stores trap (cause 4/6) rather than being split in hardware
- Interrupts: timer and one combined external line (GPIO | UART); no nesting support beyond what software does

---

## Documentation

See [`doc/BRV32P_Design_Report.md`](doc/BRV32P_Design_Report.md) for a detailed micro-architecture description covering pipeline staging, cache organisation, the AXI interconnect, and peripheral register maps.

The [specification](doc/specification.md): its requirements, each with an acceptance criterion, a status and a traceability row to its evidence.

The [showcase site](site/README.md) (`site/`, static, built from these documents by `site/build.py`) plays real pipeline traces cycle by cycle and charts the CPI, predictor, cache and Fmax results. A second page, [RISC history](site/src/history.html) (`site/history.html` when built), traces reduced instruction sets from the CDC 6600 and the IBM 801 to RISC-V and this core, with a sourced timeline and lineage. A third, [RISC-V today](site/src/landscape.html) (`site/landscape.html`), surveys the RISC-V landscape as of December 2026: the ratified ISA and profiles, open and commercial cores, shipping chips, software, verification and the market, each claim sourced.

### Learn more

Each topic has public teaching material in the same account; this core is the worked example for it.

| Topic | Material |
|---|---|
| The AXI bus | [AMBA](https://github.com/BrendanJamesLynskey/AMBA), [AXI4 crossbar](https://github.com/BrendanJamesLynskey/AXI4_Crossbar) |
| Coherence (one hart here, for contrast) | [MESI cache controller](https://github.com/BrendanJamesLynskey/Cache_Controller_MESI) |
| The same flow on another ISA | [AArch64 bare metal](https://github.com/BrendanJamesLynskey/AArch64_Bare_Metal) |
| Software tiers, Linux later | [MMU](https://github.com/BrendanJamesLynskey/MMU), [PLIC](https://github.com/BrendanJamesLynskey/RISCV_PLIC), [SoC](https://github.com/BrendanJamesLynskey/RISCV_SoC) |

Verification track: [`doc/verification/README.md`](doc/verification/README.md) (layers and evidence) and
[`doc/verification/01-formal.md`](doc/verification/01-formal.md) (formal verification walkthrough and exercises),
[`doc/verification/02-random-and-coverage.md`](doc/verification/02-random-and-coverage.md) (random streams, coverage and exercises),
[`doc/verification/03-cocotb-pyuvm.md`](doc/verification/03-cocotb-pyuvm.md) (unit benches, the pyuvm D-cache environment, mutation testing and exercises),
[`doc/verification/04-uvm.md`](doc/verification/04-uvm.md) (the UVM environment in xsim, interrupts, coverage and exercises) and
[`doc/verification/testplan.md`](doc/verification/testplan.md) (features, tests, coverage points and the sign-off table).

Software on this core: bare metal (the benchmarks and firmware in `tests/`), an RTOS ([`doc/rtos.md`](doc/rtos.md): FreeRTOS, one ELF on the RTL and the QEMU model), and Linux (it boots to a shell on a Linux-capable variant of the QEMU model, [QEMU_BRV32P](https://github.com/BrendanJamesLynskey/QEMU_BRV32P) `docs/linux.md`; the RTL stages are planned).

---

## Licence

Apache License 2.0 ([LICENSE](LICENSE)). Third-party code keeps its own licence, listed in [NOTICE](NOTICE):
riscv-formal (ISC), FreeRTOS-Kernel (MIT) and the pq-crystals ML-KEM reference algorithms (public domain or Apache-2.0).

---

## FPGA results

Out-of-context synthesis, place and route with `scripts/vivado_ooc.tcl`. Vivado 2025.2; part xc7a100tcsg324-1, the
Artix-7 on a Digilent Nexys A7-100T; a 10 ns constraint, to measure the achievable clock (the board runs at 50 MHz). Whole SoC, with the 32 KB SRAM.

| Resource | Used | Available | |
|---|---|---|---|
| LUTs | 15,703 | 63,400 | 24.8% (per-unit costs are in the Fmax history below, each measured when the unit was added) |
| Registers | 10,936 | 126,800 | 8.6% |
| Block RAM (36 Kb tiles) | 11 | 135 | 8 for the 32 KB SRAM, 3 (two RAMB36 and two 18 Kb halves) for the 8 KB I-cache |
| DSP48 | 17 | 240 | the 33×33 RV32M multiplier, the DSP unit's 16×16 multipliers and the mod-q unit's |
| **Fmax** | **65.6 MHz** | | WNS −5.24 ns at 10 ns (5 Dec 2026, the build with the read-only CSR fix and the counters' carry formed after the flip-flops; a tie with the 66.1 MHz before it inside the noise, the same path from `rd_addr_mem` to the counters, one run, a tool estimate). Before it: WNS −5.13 ns at 10 ns (4 Dec 2026, the build with Zcb and Zicond and the counters counted one cycle late on top of the B extension, call and return prediction and the 8 KB I-cache; the same build without Zcb and Zicond gave 66.0 MHz (WNS −5.16 ns), a tie inside the noise; the build before the late count, with the B extension, gave 58.2 MHz (58.7 MHz with Zcb and Zicond), and the build before the B extension the B extension gave 60.0 MHz (57.7 MHz when re-run in the same session as this one), the 8 KB build before call and return prediction 57.2 MHz, the 2 KB build 58.7 MHz and a 16 KB build 60.1 MHz, the same worst path each time, so the spread is run-to-run noise (about ±1.5 MHz) rather than a loss; earlier builds reached 63.9 to 67.4 MHz, see the history below) |
| Power (vectorless) | 236 mW | | 151 mW dynamic and 85 mW static at the 100 MHz constraint (240 mW without Zcb and Zicond, 271 mW with them before the late count, 285 mW for the build before the B extension, 266 mW when that build was re-run in the same session, and 255 mW before call and return prediction; the estimator's activity propagation, not the B logic, moves the dynamic figure); default toggle rates, so a comparison between designs, not a program's power |
| Power (simulated activity) | 256 / 200 mW | | Measured on the 63.9 MHz build. ML-KEM polynomial products, pq-crystals' reference C / the `mq_unit` kernels (`tests/power/run_saif.sh`): 241 vs 30.9 µJ per product, 7.8× less energy; RTL SAIF, 7% of nets matched, so estimates ([details](doc/lattice_crypto.md#step-5-power-from-simulated-activity)) |

**Critical path** (18 logic levels, 14.9 ns, 74% routing): the redirect loop, from the forwarding
compare on `rd_addr_mem` through branch resolve, the BTB target and the loop unit's redirect compare into the
clock enable of `raw_ex`, the instruction-word register (without Zcb and Zicond it ended at the pending-event flip-flop of a performance counter; 21 levels, 15.1 ns). The counters used to end it at a 64-bit clock enable (24 levels, 16.9 ns,
74% routing); they are now counted one cycle late and read exactly ([doc/fmax_study.md](doc/fmax_study.md), step 1a, counter part built; the rest of step 1a is the plan).

In the 63.9 MHz build (25 logic levels, 15.5 ns, 68% routing) it was the accumulator readback (`acc.rd`'s rounding and
saturation) into the EX result register. Before it, fetch, from `pc_if` through the I-cache tag and data
LUT-RAM reads and the RV32C alignment into the IF/ID register (18 levels, 15.3 ns). In other runs it was the
next-PC loop through the same reads (15.3 ns), or forwarding into a branch target and the mispredict logic
(14.5 ns).
The worst path moves between runs. Two limits take turns: fetching, aligning and predicting in one cycle, and
resolving a branch in EX on forwarded operands. Raising Fmax much further means splitting fetch over two stages
and taking the branch target off the forwarding path.

The path before this (16.0 ns, at 62.2 MHz) was a CSR read in MEM forwarded combinationally into EX. Its value
was `mip`, straight from a peripheral's interrupt line, and it passed through a branch target and the mispredict
logic. The fix is the one used for the multiply: a CSR result is not forwarded from MEM. A dependent instruction
waits a cycle (the csr-use interlock) and takes the value from WB. The DSP benchmarks did not change by a single
cycle; code rarely uses a CSR value in the very next instruction. Fetching, aligning and
predicting in one cycle is what limits the clock now; splitting fetch into two stages is the next step for Fmax.

**How it got here.**

| Change | Fmax | Critical path after it |
|---|---|---|
| Before the early straddle | 61.6 MHz | forwarding → 32×32 multiplier in EX |
| Early straddle | 58.4 MHz | the same |
| Xbrvdsp step 1 (DSP unit) | 58.8 MHz | the same; the DSP unit cost 390 LUTs and 3 DSP48s |
| Multiply moved to MEM | 64.3 MHz | branch resolution → `kill` → the divider's operand-register enables |
| Divider operand registers no longer gated by `kill` | 65.7 MHz | the next-PC loop |
| Xbrvdsp step 2 (address generators) | 66.3 MHz | fetch: I-cache read, alignment, into the IF/ID register; the AGU cost 197 LUTs and 192 registers |
| Xbrvdsp step 4 (hardware loop) | 65.9 MHz | the next-PC loop; the loop unit cost 120 LUTs and 64 registers |
| Xbrvdsp step 5a (`sadd`, `ssub`) | 65.0 MHz | a CSR read in MEM (`mip`, from a peripheral's interrupt line) forwarded into a branch in EX, to the mispredict flush's enables: an existing path, not through `sadd`; `sadd`/`ssub` cost 32 LUTs |
| Xbrvdsp step 5b (bit-reversed addressing) | 65.5 MHz | the next-PC loop again; the mode cost the AGU 40 LUTs and 4 registers |
| Xbrvdsp step 5c (packed halves) | 62.2 MHz | the CSR-read forwarding path again, now 16.0 ns: a peripheral's interrupt line into `mip`, read in MEM, forwarded into EX, through a branch target and the mispredict, into the ID/EX register; the packed halves cost 26 LUTs, off that path |
| CSR results forwarded from WB (csr-use interlock) | 65.6 MHz | fetch: the I-cache read and alignment into IF/ID, and the next-PC loop (the five worst paths); 54 LUTs fewer |
| Zbkb and Zknh (`zk_unit`) | 67.4 MHz (placement noise: the unit is not on the worst path) | forwarding into a branch target and the mispredict, into the ID/EX register; Zk cost about 730 LUTs, with one rotator shared by `ror`, `rori` and `rol` (two separate rotators cost about 1,140) |
| Zkne and Zknd (AES) | 65.3 MHz | the next-PC loop; AES cost 489 LUTs (two S-boxes and the GF(2⁸) constant multiplies) |
| Zbkc and Zbkx | 64.1 MHz | fetch into IF/ID (15.5 ns), not the new unit; 567 LUTs, mostly the 32×32 carry-less multiplier array |
| Packed GF(2⁸) multiply (`gf_unit`) | 65.3 MHz | fetch into IF/ID (18 logic levels), not the new unit; `gf_unit` 186 LUTs and 8 registers (the design grew 408 LUTs, the rest in result selection and placement) |
| Arithmetic mod q, first version (whole reduction in MEM) | 47.5 MHz | the new unit: two multipliers in series and three add-and-compare stages in MEM (21 ns) |
| Arithmetic mod q (`mq_unit`) | **63.9 MHz** | `acc.rd`'s rounding and saturation into the EX result register, not the new unit; `mq_unit` 1,291 LUTs, 97 registers and 9 DSP48s, with the quotient for ζ precomputed so that EX and MEM each hold one multiplier in series; vectorless power 192 → 222 mW |
| Two-stage fetch: block-RAM I-cache read a cycle ahead (`fmax-fetch2`) | 64.3 MHz (WNS −5.54 ns; a tie with 63.9 within the ±1.5 MHz run-to-run noise; one run) | BRAM output → RV32C alignment → sequential next-PC → BRAM address (13 logic levels, down from 25). 10,951 LUTs (−938), 8,028 FFs, 8 RAMB36 + 4 RAMB18, 16 DSP. The 22 kernels take 356,776 cycles (+1.36%: a mispredict, trap, MRET or FENCE.I now costs 3 bubbles, not 2), so time per set is 5.55 ms against 5.51 ms: slightly slower, not a win. Whole ML-KEM-512 (four operations, ref / ext): 6,439,169 / 5,424,391 cycles, +0.5% / +0.4%. Vivado 2025.2, OOC, xc7a100tcsg324-1; cycles from the first to the last benchmark marker, SIM=verilator |
| Registered BTB/BHT lookup, indexed from the next PC, no taken-branch bubble (`fmax-bp-reg`, PR #38, tried and closed, not merged) | 62.3 MHz (WNS −6.06 ns; 2 MHz below the step before, at the edge of the ±1.5 MHz noise; one run). Not an improvement | BRAM output → RV32C alignment → `pc + 2/4` carry chain → BTB tag compare → predictor register (19 logic levels): the lookup address is the next-PC loop, so the read moved onto that loop instead of off it. 10,972 LUTs, 8,046 FFs, 8 RAMB36 + 4 RAMB18, 16 DSP. Cycles identical to `fmax-fetch2` on the 22 kernels (356,776) and on all of ML-KEM-512 (6,439,169 / 5,424,391): time per set 5.73 ms against 5.55 ms (worse). Vivado 2025.2, OOC, xc7a100tcsg324-1 |
| Main re-measured, 2 Dec 2026 (every feature merged since the rows above) | 58.5 MHz (WNS −7.11 ns; one run) | the redirect and counter loop: the forwarding compare on `rd_addr_mem`, branch resolve, the BTB target, the loop unit's `last_redirect` compare, the performance events, into the clock enable of a 64-bit `hpmcounter` (22 logic levels, 74% routing). 13,659 LUTs, 9,888 FFs, 16 DSP. Vivado 2025.2, OOC, xc7a100tcsg324-1; step 1a of [doc/fmax_study.md](doc/fmax_study.md) is the plan for this path |
| Multiplier paths pipelined into MEM (step 1b of [doc/fmax_study.md](doc/fmax_study.md)) | **58.7 MHz** (WNS −7.05 ns; a tie with main; one run) | the same redirect and counter loop (16.8 ns); 14,073 LUTs, 9,884 FFs, 10 RAMB tiles, 17 DSP. The FPGA gains nothing from this step, the multipliers were not its limit; as a chip it raises the clock 29% (sky130) and 31% (ASAP7) ([doc/asic_estimate.md](doc/asic_estimate.md)) |
| 8 KB I-cache by default, chosen from Embench IoT and CoreMark ([doc/cache_sweeps.md](doc/cache_sweeps.md)) | **57.2 MHz** (WNS −7.49 ns; a tie with the 2 KB build, inside the noise; one run) | the same redirect and counter loop (17.2 ns, 25 logic levels): the cache is not on it at any size (2, 4, 8 and 16 KB were each built; 16 KB gave 60.1 MHz). 15,008 LUTs (+935), 10,473 FFs (+589), 11 RAMB tiles (+1), 17 DSP; the extra LUTs and FFs are mostly the I-cache's valid and LRU bits, kept in flip-flops for the one-cycle FENCE.I clear. Embench IoT 0.59 to 0.75 per MHz, CoreMark 2.54 to 2.56, no benchmark slower (simulation). 16 KB was not taken: it left the soak board build +0.12 ns of slack at 50 MHz |
| Call and return prediction: the BTB learns JAL and JALR, a 4-entry return-address stack predicts returns ([doc/branch_prediction.md](doc/branch_prediction.md#jumps-calls-and-returns)) | **60.0 MHz** (WNS −6.66 ns; a tie with the step before, inside the noise; one run) | the same redirect and counter loop (16.4 ns, 25 logic levels), not through the stack. 15,124 LUTs (+116), 10,885 FFs (+412: the two 4-entry stacks of return addresses and three bits per BTB entry), 11 RAMB tiles, 17 DSP. Board builds at 50 MHz: board-top +0.910 ns, soak +0.695 ns of setup slack (tool estimates) |
| The B extension: Zba, Zbb, Zbs on the Zbkb logic ([doc/b_extension.md](doc/b_extension.md)) | 58.2 MHz (WNS −7.20 ns; 1.8 MHz below the figure of the step before, but a re-run of main in the same session gave 57.7 MHz, WNS −7.32 ns, so the two builds tie inside the ±1.5 MHz noise; one run each) | the same redirect and counter loop (16.9 ns, 24 logic levels): the forwarding compare on `rd_addr_mem` into the clock enable of a 64-bit `hpmcounter`, not through the B logic. 15,534 LUTs (+388 against the same-session re-run of main, 15,146; +410 against the figure above), 10,944 FFs (+12 against 10,932; +59 against the figure above: no B register exists, the spread is place and route's), 11 RAMB tiles, 17 DSP. Board builds at 50 MHz: board top +1.540 ns (+0.910 before), soak build +0.672 ns (+0.695 before), against the +0.5 ns of REQ-FPGA-5 |
| Counters counted one cycle late, read exactly: 32 + 32 bits with a registered event and carry (step 1a, counter part, of [doc/fmax_study.md](doc/fmax_study.md#step-1a-counters-built-the-counter-end-of-the-redirect-loop)) | **66.0 MHz** (WNS −5.16 ns; +7.8 MHz on the build before, against a run-to-run spread of about 1.5 MHz; one run, a tool estimate) | the redirect loop still, but no longer through a 64-bit clock enable: forwarding compare on `rd_addr_wb` into the counter's pending-event flip-flop (15.1 ns, 21 logic levels, 72% routing). 15,753 LUTs (+219), 10,989 FFs (+45), 11 RAMB tiles, 17 DSP. Board builds at 50 MHz: board top +1.960 ns (+1.540 before), soak build +1.079 ns (+0.672 before), against the +0.5 ns of REQ-FPGA-5 |
| Zcb and Zicond: the compressed byte and halfword accesses and one-operand forms in the RV32C expander, `czero` in `zk_unit` ([doc/zcb_zicond.md](doc/zcb_zicond.md)) | 58.7 MHz (WNS −7.02 ns, measured before the counters' late count; a tie with the step before inside the ±1.5 MHz noise; one run) | the same redirect and counter loop (16.7 ns, 23 logic levels), not through the expander or `zk_unit` (+3.12 ns of slack at worst through `zk_unit` on the soak build). 15,844 LUTs (+310), 10,878 FFs (−66, place and route's: the new `insn_ex` register adds about 30), 11 RAMB tiles, 17 DSP. Board builds at 50 MHz: board top +1.110 ns (+1.540 before), soak build +0.263 ns (+0.672 before), below the +0.5 ns of REQ-FPGA-5 on the same path, one run; re-run with the counters counted one cycle late: board top +1.464 ns, soak build +1.351 ns, above the margin |
| Zcb and Zicond on the counters counted one cycle late (the two rows above, merged; [doc/zcb_zicond.md](doc/zcb_zicond.md)) | **66.1 MHz** (WNS −5.13 ns; a tie with the row before inside the ±1.5 MHz noise; one run, a tool estimate) | the redirect loop through the forwarding compare on `rd_addr_mem` into the clock enable of `raw_ex` (14.9 ns, 18 logic levels, 74% routing), not through the expander or `zk_unit`. 15,684 LUTs (−69 against the row before; the spread is place and route's), 10,954 FFs (−35), 11 RAMB tiles, 17 DSP. Board builds at 50 MHz: board top +1.464 ns, soak build +1.351 ns, above the +0.5 ns of REQ-FPGA-5 |
| Read-only CSR forms write nothing (bug 5) and the counters' carry formed after the flip-flops (PR #99; [doc/performance_counters.md](doc/performance_counters.md)) | **65.6 MHz** (WNS −5.24 ns; a tie with the row before inside the ±1.5 MHz noise; one run, a tool estimate, 5 Dec 2026) | the same loop, from `rd_addr_mem` to the counters' pending bits (15.2 ns, 22 logic levels). 15,703 LUTs (+19), 10,936 FFs (−18). Board builds at 50 MHz: board top +1.238 ns, soak +1.397 ns |

Moving the multiply also cut the DSP48s from 15 to 7: the old RTL wrote three 64-bit products (signed × signed,
signed × unsigned, unsigned × unsigned), and Vivado built each. One 33×33 signed multiply with the operands
sign- or zero-extended covers all four instructions. The divider fix keeps the flush only on the control
registers (`div_active`, `div_count`); a killed division leaves `div_active` low, so the operand registers need
not be gated.

**What changed to get here.** An earlier run built every memory from flip-flops (about 43k LUTs and 78k
registers; it did not fit an Artix-7 35T). Two coding changes fixed it:
- The memories are no longer accessed inside async-reset processes: the SRAM became block RAM, and the cache
  arrays became LUT RAM.
- The cache arrays are now 1-D: Vivado does not map a 3-D array to RAM.

The branch predictor's tables are still registers (4,668 with the return-address stack), because each entry is reset.
