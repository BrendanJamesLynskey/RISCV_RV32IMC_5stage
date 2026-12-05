---
title: BRV32P Datasheet
docnum: BRV32P-DSH
revision: 1.0
date: 2026-12-03
status: Released
abstract: BRV32P is a 32-bit RISC-V soft core (RV32IMACB, Machine mode) with a five-stage in-order pipeline, branch prediction, an 8 KB instruction cache and a 2 KB data cache, an AXI4-Lite fabric and a small peripheral set. It implements the ratified B extension (Zba, Zbb, Zbs), Zcb and Zicond, and adds the ratified scalar-cryptography extensions (Zbkb, Zbkc, Zbkx, Zknh, Zkne, Zknd), a Zkr entropy source, and its own Xbrvdsp extension for signal processing, finite fields and ML-KEM arithmetic. This datasheet gives the features, interfaces, parameters, memory map, performance, FPGA and ASIC implementation results, security features, software support, verification status and known limitations. Every number names its source document and whether it was measured on the board, came from simulation or is a tool estimate.
---

## Product summary

<div style="column-count:2; column-gap:8mm; font-size:9pt; line-height:1.35; margin:1mm 0 2mm;">
<ul style="margin:0; padding-left:5mm;">
<li><b>RV32IMACB</b> with Zicsr, Zifencei, Zcb and Zicond; Machine mode; B is Zba, Zbb and Zbs</li>
<li><b>Scalar cryptography:</b> Zbkb, Zbkc, Zbkx, Zknh, Zkne, Zknd (all of Zkn)</li>
<li><b>Zkr entropy source</b> with hardware health tests</li>
<li><b>Xbrvdsp</b> custom extension: 40-bit MAC, address generators, hardware loop, saturating and packed SIMD, GF(2<sup>8</sup>) multiply, mod-q arithmetic and NTT butterflies for ML-KEM</li>
<li><b>Five-stage in-order pipeline</b>, full forwarding, one-bubble interlocks</li>
<li><b>Branch prediction:</b> 2-bit BHT (256) and BTB (64) for branches and jumps, 4-entry return-address stack; five direction predictors selectable</li>
<li><b>Caches:</b> 8 KB 2-way I-cache, 2 KB 2-way write-through D-cache</li>
<li><b>AXI4-Lite</b> 2 × 2 fabric; VALID/READY rules proved</li>
<li><b>Counters:</b> 64-bit cycle and instret; 14 event counters (Zihpm)</li>
<li><b>Peripherals:</b> GPIO, UART, timer, secure-boot fuse block and fetch gate</li>
<li><b>Portable RTL:</b> Verilog-2001; no vendor primitives in the core or SoC</li>
<li><b>Verified:</b> Spike lockstep, riscv-formal, UVM, 431,759 programs on the board</li>
<li><b>Software:</b> GCC, Spike, a QEMU model, FreeRTOS</li>
<li><b>Licence:</b> Apache-2.0 (<code>LICENSE</code>, <code>NOTICE</code>)</li>
</ul>
</div>

<!-- data:keyfigs -->
<table style="font-size:8.4pt;">
<colgroup><col style="width:23%"><col style="width:43%"><col style="width:7%"><col style="width:27%"></colgroup>
<thead><tr><th>Key figure</th><th>Value</th><th>Type</th><th>Source</th></tr></thead><tbody>
<tr><td>Clock on the board</td><td>50 MHz, fixed; every board build meets timing, setup slack +0.220 to +1.685 ns</td><td>Board, Tool</td><td><code>doc/board_bringup.md</code>, <code>doc/specification.md</code></td></tr>
<tr><td>FPGA, out of context</td><td>Fmax 65.6 MHz (WNS −5.24 ns, 5 Dec 2026, after the read-only CSR fix: a tie inside the noise) and before it 66.1 MHz (a characteristic; 66.0 MHz without Zcb and Zicond; 57.2 to 60.0 MHz in the builds before the counters were counted one cycle late, the same loop, whose counter end was then a 64-bit clock enable); 15,684 LUTs, 10,954 FFs, 17 DSP48, with the B extension, Zcb and Zicond and the counters counted one cycle late</td><td>Tool</td><td><code>doc/fmax_study.md</code></td></tr>
<tr><td>CoreMark/MHz, Embench-IoT</td><td>CoreMark 2.66 per MHz (<code>-O2</code>), 3.01 (<code>-O3 -funroll-loops</code>); Embench-IoT speed 0.78 per MHz, size 1.20 (8 KB I-cache, call and return prediction); with the B extension in the compiler's flags 2.74 and 3.13, Embench 0.81; with Zcb and Zicond added 2.76 and 3.09, Embench 0.81</td><td>Sim</td><td><code>doc/industry_benchmarks.md</code></td></tr>
<tr><td>ASIC, routed</td><td>sky130 88.7 MHz, 0.711 mm²; ASAP7 781 MHz, 0.0111 mm² (2 KB I-cache build; the 8 KB default has not been through the flow)</td><td>Tool</td><td><code>doc/asic_estimate.md</code></td></tr>
<tr><td>ML-KEM-512 at 50 MHz</td><td>KeyGen 25.8, Encaps 26.2, Decaps 27.9 ms; Decaps equal cycles for valid and tampered input (6 keys)</td><td>Board</td><td><code>doc/kem_demo.md</code>, <code>doc/constant_time.md</code></td></tr>
<tr><td>Random programs vs Spike</td><td>431,759, no core mismatch</td><td>Board</td><td><code>doc/board_soak.md</code></td></tr>
<tr><td>Extension speed-ups</td><td>up to 14.5× (kernels); 1.22–1.41× (whole ML-KEM); Decaps 761,315 cycles (8 KB I-cache), under the Cortex-M4 portable-C 888,653</td><td>Sim</td><td><code>README.md</code></td></tr>
<tr><td>Board build power</td><td>0.287 W at 50 MHz</td><td>Tool</td><td><code>doc/board_bringup.md</code></td></tr>
</tbody></table>

![SoC block diagram, default sizes (RTL: rtl/brv32p_soc.v, rtl/core/).](fig/dsh_block.svg)

## Overview and applications

BRV32P is a core built from an original design: a single-issue, five-stage RV32IMAC pipeline written in
Verilog-2001, with its caches, an AXI4-Lite fabric, SRAM and peripherals as a small system-on-chip
(`rtl/brv32p_soc.v`). Its distinguishing feature is a set of instruction extensions for the workloads small
embedded processors now carry: the ratified scalar-cryptography extensions, an entropy source, and Xbrvdsp, a custom
extension for fixed-point signal processing, finite-field arithmetic and the lattice arithmetic of ML-KEM
(FIPS 203). The same RTL runs on an Artix-7 FPGA board and has been taken through an open-source ASIC flow to a
routed layout on two process kits. In Figure 1, blue marks the base ISA, orange the extensions and security blocks, green
the memory system and sky blue the peripherals (offsets from `0x2000_0000`; the test harness exists only with
`HARNESS_EN` = 1).

#### Applications

- **Post-quantum key exchange:** ML-KEM-512 with the mod-q kernels and constant-time Decaps; run on the board
  against a laptop over the UART (`doc/kem_demo.md`).
- **Secure boot:** the boot ROM hashes the image with Zknh, a write-once fuse block compares, a gate stops fetch; a
  genuine image boots and a one-bit-flipped image is refused on the board (`doc/secure_boot.md`).
- **Real-time audio DSP:** a 512-point STFT at 305 frames/s with no dropped frame on the board (`doc/stft_demo.md`).
- **Error-correcting codes and CRCs:** `gfmul4` and carry-less multiply (Reed–Solomon syndromes 14.5×, CRC-32 4.2×,
  simulation, `README.md`).
- **Small RTOS systems:** FreeRTOS on the RTL and the QEMU model (`doc/rtos.md`).
- **Micro-architecture teaching and research:** pipeline trace, CPI by cause, selectable predictors, cache sweeps
  (`doc/pipeline_trace.md`, `doc/cpi_breakdown.md`).

#### Purpose and scope of this document

This datasheet summarises the core for an engineer deciding whether to use it, and points to the controlled
documents that hold the detail: the requirements (BRV32P-RS), the design (BRV32P-DS) and the verification plan and
status (BRV32P-VP). It covers the core and SoC in the repository at the date above. Numbers are quoted from the
documents in `doc/`, each named where it is used; where two documents disagree, the newer measurement is used and
the difference is noted.

Each number carries its type. **Board**: measured on the Digilent Nexys A7-100T (Artix-7 xc7a100t). **Sim**:
simulation of the RTL. **Tool**: tool estimate (Vivado, or the open ASIC flow). **RTL**: a property read from the
design source. **Formal**: a proof.

## ISA support

<!-- data:isa -->
| Extension or feature | Status | Notes | Source |
|---|---|---|---|
| RV32I | Supported | All of `rv32ui` passes in Spike lockstep, plain and assembled with C; misaligned loads and stores trap (cause 4 or 6) rather than being split | `README.md`, verification status |
| M | Supported | Multiplies: one 33×33 signed multiplier in MEM (result after one bubble to a dependent instruction). Divides: 32-step restoring divider in EX, stalling the pipeline | `README.md`, pipeline overview |
| A | Supported (one hart) | LR.W, SC.W and the nine AMO*.W; `aq`/`rl` accepted; one word reservation cleared by SC, traps and MRET. No Zacas, Zabha or Zawrs | `doc/a_extension.md` |
| C | Supported | 16-bit instructions expanded in ID; 32-bit instructions may straddle words; every reserved encoding raises illegal instruction | `README.md` |
| Zicsr | Supported | All six CSR instructions | `rtl/core/csr.v` |
| Zifencei | Supported | FENCE.I invalidates the I-cache and refetches | `README.md`, cache coherence |
| Zicntr | Partial | 64-bit `cycle`/`instret` and the `m` forms; `time`/`timeh` not implemented (the timer is memory-mapped) | `doc/performance_counters.md` |
| Zihpm | Supported | `mhpmcounter3`–`16` (64-bit), `mhpmevent3`–`16`, `mcountinhibit`; 15 events | `doc/performance_counters.md` |
| Zkn: Zbkb, Zbkc, Zbkx, Zknh, Zkne, Zknd | Supported | Bit manipulation for crypto, carry-less multiply, crossbar permutes; SHA-256/512 sigma functions; AES encrypt and decrypt rounds | `doc/crypto_extensions.md` |
| Zkt | Supported (measured) | AES on Zkne takes the same cycles for two keys and plaintexts; the listed instructions have no data-dependent stall | `doc/crypto_extensions.md` |
| Zkr | Partial | `seed` CSR (0x015) with BIST, WAIT, ES16 and DEAD and hardware health tests; simulated only; ring-oscillator source not yet run on a board; no `mseccfg` | `doc/entropy_source.md` |
| B: Zba, Zbb, Zbs | Supported | The 29 RV32 instructions, on the Zbkb logic; `misa` bit 1 set | `doc/b_extension.md` |
| Zcb, Zicond | Supported | Zcb's eleven RV32 instructions (16-bit byte and halfword accesses, extensions, `c.not`, `c.mul`; not `c.zext.w`) and `czero.eqz`, `czero.nez` | `doc/zcb_zicond.md` |
| Zks, F, D, V | Not supported | No floating point or vector unit | `README.md`, features |
| Xbrvdsp (custom-0, custom-1) | Supported | MAC/40-bit accumulator, AGU `ar0`–`ar3`, hardware loop, `sadd`/`ssub`, packed halves | `doc/dsp_extension.md` |
| Xbrvdsp GF(2<sup>8</sup>) | Supported | `gfmul4`: four byte lanes, programmable field polynomial (`gf.cfg`) | `doc/finite_fields.md` |
| Xbrvdsp mod q | Supported | Two 16-bit lanes, Montgomery multiply, Cooley–Tukey and Gentleman–Sande butterflies (`ctadd2`, `gsmul2`, `mqmul2`, ...) | `doc/lattice_crypto.md` |
| Machine mode | Supported | `mstatus` (MPP reads `0b11`), `misa` = `0x40001107`, `mie`, `mip`, `mtvec` (direct mode), `mscratch`, `mepc`, `mcause`, `mtval`, `mhartid` | `rtl/core/csr.v` |
| S and U modes, Sv32, PMP | Not supported | Machine mode only: no MMU, no physical memory protection | `doc/specification.md`, REQ-ISA-5 |
| WFI | Not supported | Traps as illegal instruction (see Errata) | `doc/rtos.md` |
| Debug (Sdext), trigger module | Not supported | No debug module; programs load through the bitstream or a UART loader | `doc/board_bringup.md` |

## Micro-architecture

![Pipeline and the unit in each stage, with forwarding paths and the cost of each hazard in bubbles. Costs are measured in simulation by the directed micro-test tests/bench/cpi_micro.S (doc/cpi_breakdown.md) and, for acc.rd after a MAC, by doc/fmax_study.md step 1b.](fig/dsh_pipeline.svg)

### Pipeline

Figure 2 shows what each stage does (sources: `rtl/core/brv32p_core.v`; `README.md`, pipeline overview and design
notes; `doc/fmax_study.md`, step 1b, for the units moved into MEM). The I-cache is read one cycle ahead from the next
PC, so fetch spans the cycle before IF. 16-bit instructions are expanded in ID, and a 32-bit instruction that
straddles two words is joined by the aligner. The register file has a write-through bypass, so a read in ID sees a
write in WB in the same cycle. The cost of each hazard:

<!-- data:hazards -->
| Event | Cost (bubbles) | Type | Source |
|---|---|---|---|
| Load, MUL or CSR result used next | 1 | Sim | `doc/cpi_breakdown.md` |
| Branch mispredicted (in EX) | 3 | Sim | `doc/cpi_breakdown.md` |
| Trap, MRET, FENCE.I | 3 | Sim | `README.md`, FPGA results (`fmax-fetch2`) |
| `acc.rd*` right after a MAC | 2 (1 with one instruction between) | Sim | `doc/fmax_study.md` |
| `gsmul2`, `mqmul2` | 1 extra MEM cycle | Sim | `doc/fmax_study.md` |
| Divide | holds EX for the 32-step division | RTL | `README.md` |
| Taken branch, predicted | 0 | Sim | `doc/cpi_breakdown.md` |

### Branch prediction

The direction predictor is chosen at build time by `BP_KIND` (`rtl/core/branch_predictor.v`); the BTB, its interface
and the pipeline are the same for all kinds (`doc/branch_prediction.md`).

| `BP_KIND` | Predictor | Notes |
|---|---|---|
| 0 | Static not-taken | |
| 1 | One bit per entry | |
| 2 | Two-bit saturating counters, indexed by `pc[8:1]` | **Default** |
| 3 | gshare, `BP_GH_BITS` of global history | |
| 4 | Tournament of kinds 2 and 3 | |

The BTB has 64 entries indexed and tagged by halfword address (`pc[31:1]`); the BHT has 64, 256 (default) or 1,024
entries. The BTB also learns jumps (JAL always, other JALR as their last target), predicted taken whatever the BHT
says, and a 4-entry return-address stack predicts returns by the RISC-V hint table (x1 and x5 are the link
registers), restored from a committed copy on every redirect; a predicted jump costs nothing
(`doc/branch_prediction.md`).

### Caches

| | I-cache | D-cache |
|---|---|---|
| Capacity, ways, line | 8 KB, 2-way, 16-byte lines (256 sets) | 2 KB, 2-way, 16-byte lines (64 sets) |
| Implementation | Block RAM (`ram_style = "block"`), read a cycle ahead | LUT RAM arrays |
| Write policy | Read-only, filled on a miss | Write-through, write-allocate, write buffer |
| Replacement | One bit per set | One bit per set |
| Coherence | FENCE.I invalidates | Peripheral window (`addr[31:28]` = `0x2`) bypasses the cache |
| Size options | `IC_SETS` 16–256 (512 B–8 KB; default 256) | `DC_SETS` 16–256 |

Sources: `README.md` (features, cache coherence), `rtl/cache/icache.v`, `doc/cache_sweeps.md`. Ways and line size are
fixed in the cache logic; other organisations were studied in a model only (`doc/cache_sweeps.md`).

## Interfaces

#### SoC ports (`brv32p_soc`)

<!-- data:ports -->
| Port | Dir | Width | Description |
|---|---|---|---|
| `clk` | in | 1 | Single clock; every register is on its rising edge |
| `rst_n` | in | 1 | Asynchronous active-low reset |
| `gpio_in` / `gpio_out` | in / out | 32 / 32 | GPIO pins (inputs synchronised inside the block) |
| `uart_rx` / `uart_tx` | in / out | 1 / 1 | UART, 8N1 |
| `boot_status` | out | 2 | Secure-boot status: 0 running, 1 booted, 2 refused |
| `perf_cnt` | out | 480 | `minstret` and `mhpmcounter3`–`16`, low 32 bits each (for a hardware dashboard) |
| `dash_addr`, `dash_wr`, `dash_wdata` | out | 8, 1, 32 | Write-only text registers at `0x2000_0400` |
| `x_slot`, `x_addr`, `x_rd`, `x_wr`, `x_wdata`, `x_rdata` | out / in | 3, 8, 1, 1, 32, 32 | Extension peripheral bus, bridge slots 5–7 (`0x2000_0500`–`0x2000_07FF`) |
| `h_addr`, `h_rd`, `h_wr`, `h_wdata`, `h_rdata` | out / in | 8, 1, 1, 32, 32 | Test-harness slot 8 (`0x2000_0800`); `h_rdata` tied low when unused |

Source: `rtl/brv32p_soc.v`.

#### Core ports (`brv32p_core`)

| Group | Signals | Notes |
|---|---|---|
| Instruction memory | `imem_addr[31:0]`, `imem_rd`, `imem_rdata[31:0]`, `imem_ready` | Word reads; the I-cache is addressed with the next PC |
| Data memory | `dmem_addr`, `dmem_rd`, `dmem_wr`, `dmem_width[1:0]`, `dmem_sign_ext`, `dmem_wdata`, `dmem_rdata`, `dmem_ready`, `dmem_hold` | `dmem_hold` stops a finished uncached access repeating while MEM is held |
| Interrupts | `ext_irq`, `timer_irq` | Level-sensitive; the SoC drives `ext_irq` with GPIO OR UART |
| Cache control | `icache_invalidate` | Driven by FENCE.I |
| Retire port | `retire_valid`, `retire_pc`, `retire_insn`, `retire_rd_*`, `retire_mem_*` | Used by the testbenches for Spike lockstep |
| RVFI | `rvfi_*` | Formal builds only, for riscv-formal (`rtl/pkg/brv32p_rvfi.vh`) |

Source: `rtl/core/brv32p_core.v`.

#### Bus interface

The fabric is AXI4-Lite with two masters (I-cache, D-cache) and two slaves (SRAM, peripheral bridge), single-beat
transactions only (no bursts), fixed-priority arbitration (`README.md`, AXI4-Lite interconnect). Its VALID/READY rules
and routing are proved for all inputs and depths with sby (`abc pdr`), and the proof found and fixed a fabric that
re-offered VALID after a handshake (`README.md`, bugs found by formal verification).

## Configuration parameters

<!-- data:params -->
| Parameter | Module | Default | Range or meaning |
|---|---|---|---|
| `MEM_DEPTH` | `brv32p_soc` | 8192 words (32 KB) | SRAM size; the board build uses 32768 (128 KB) |
| `IC_SETS`, `DC_SETS` | `brv32p_soc` | 64 | 16 to 256 sets of 2 × 16 bytes (`doc/cache_sweeps.md`) |
| `RESET_PC` | `brv32p_soc`, `brv32p_core` | `0x0000_0000` | `0x8000_0000` for the secure-boot build |
| `INIT_FILE` | `brv32p_soc` | `firmware.hex` | SRAM image (`$readmemh`) |
| `UART_CLK_DIV` | `brv32p_soc` | 867 | Bit period − 1 in clocks; the register at UART offset `0x0C` can change it |
| `FUSE_HASH` | `brv32p_soc` | 0 | 256-bit reference digest for secure boot |
| `SECBOOT_GATE` | `brv32p_soc` | 0 | 1: fetches outside `ROM_BASE`–`ROM_LIMIT` wait for status BOOTED |
| `ROM_BASE`, `ROM_LIMIT` | `brv32p_soc` | `0x8000_0000`, `0x8000_4000` | Boot ROM window |
| `BP_KIND` | `brv32p_core` | 2 | 0 to 4 (see Branch prediction) |
| `BP_BHT_ENTRIES` | `brv32p_core` | 256 | 64, 256 or 1,024 |
| `BP_GH_BITS` | `brv32p_core` | 8 | gshare and tournament history, at most log2 of the BHT size |
| `HARNESS_EN` | `nexys_a7_top` | 0 | 1: in-FPGA test harness (`doc/test_harness.md`) |
| `DASH_EN`, `STFT`, `SOAK_BREAK_RESET` | `nexys_a7_top` | 1, 0, 0 | Board options: VGA dashboard, STFT demo, serial-BREAK reset |

Sources: `rtl/brv32p_soc.v`, `rtl/core/brv32p_core.v`, `rtl/pkg/brv32p_bp.vh`, `rtl/pkg/brv32p_cache.vh`,
`rtl/board/nexys_a7_top.v`. The branch-predictor and cache defaults are also macros (`-DBP_KIND_DEFAULT=3`,
`-DIC_SETS_DEFAULT=128`) so a build can change them without editing the RTL. Every extension is always built; no
parameter removes one.

## Memory map and peripherals

<!-- data:memmap -->
| Address range | Size | Slave | Notes |
|---|---|---|---|
| `0x0000_0000`–`0x0000_7FFF` | 32 KB | SRAM | Unified code and data; every address outside `0x2xxx_xxxx` aliases it |
| `0x2000_0000` | 256 B | GPIO | Interrupt on a rising edge of an enabled input |
| `0x2000_0100` | 256 B | UART | 8N1; its interrupt is "receive data valid" |
| `0x2000_0200` | 256 B | Timer | 32-bit, prescaler, compare, auto-reload |
| `0x2000_0300` | 256 B | Secure-boot fuse block | Write-once reference digest, candidate, status |
| `0x2000_0400` | 256 B | Dashboard text | Write only |
| `0x2000_0500`–`0x2000_07FF` | 3 × 256 B | Extension slots 5–7 | On the `x_*` port |
| `0x2000_0800` | 256 B | Test harness | Only with `HARNESS_EN` = 1 |
| `0x8000_0000`–`0x8000_3FFF` | 16 KB | SRAM alias | Boot ROM window for secure boot |

The bridge decodes `addr[31:28]` = `0x2` and then `addr[11:8]`; values 9 to F of `addr[11:8]` alias slot 0
(`rtl/bus/axi_periph_bridge.v`; `README.md`, memory map).

#### Peripheral registers

| Block | Registers (offset, name, access) |
|---|---|
| GPIO | `0x00` OUT (R/W) output values; `0x04` IN (R) synchronised pins; `0x08` DIR (R/W, 1 = output); `0x0C` IE (R/W) interrupt enable per bit; `0x10` IF (R/W1C) rising-edge flags |
| UART | `0x00` TX (W) byte to send; `0x04` RX (R) received byte; `0x08` STATUS (R): bit 0 TX busy, bit 1 RX valid, bit 2 RX overrun; `0x0C` DIV (R/W) bit period − 1 |
| Timer | `0x00` CTRL (R/W): bit 0 enable, bit 1 auto-reload; `0x04` PRESCALE; `0x08` COMPARE; `0x0C` COUNT (all R/W); `0x10` STATUS (R/W1C): bit 0 match, drives `mip.MTIP` |
| Fuse | `0x00`–`0x1C` HASH[0..7] (R, locked) reference SHA-256; `0x20` STATUS (R/W): 0 running, 1 booted, 2 refused, a write of 1 granted only if CAND = HASH; `0x24` LOCK (R); `0x40`–`0x5C` CAND[0..7] (R/W) digest from the boot ROM |

Source: the RTL (`rtl/periph/gpio.v`, `uart.v`, `timer.v`, `secboot_fuse.v`).

## Performance

All figures in this section are **simulation** (Verilator or Icarus, which give identical traces,
`doc/cpi_breakdown.md`) of the RTL with `riscv64-unknown-elf-gcc -O2`, warm caches unless stated. Cycle counts
are exact for the build measured; memory-bound kernels move by a few per cent when the data layout changes
(`README.md`). The charts below are drawn by `doc/formal/fig/make_dsh_figs.py` from the tables in this section.

### CPI by cause

Every cycle in which nothing retires is charged to exactly one cause, so CPI = 1 + the sum of the cause columns
(stall cycles per instruction). Columns that are zero for every row here (csr-use, trap/MRET/FENCE.I, other) are
left out. Source: `doc/cpi_breakdown.md` (kernel windows between markers; ML-KEM-512 one operation each, from the
whole-program run, plain-C Keccak). Measured 3 Dec 2026 on the default build: 8 KB I-cache, call and return
prediction.

<!-- data:cpi -->
| Benchmark | Instrs | Cycles | CPI | load-use | mul-use | mul/div busy | mispredict | I-cache | D-cache | straddle |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| fir | 8146 | 9472 | 1.163 | 0 | 0.126 | 0 | 0.024 | 0.005 | 0 | 0.008 |
| energy | 2571 | 2847 | 1.107 | 0 | 0.100 | 0 | 0.002 | 0.005 | 0 | 0.000 |
| biquad | 13867 | 14454 | 1.042 | 0.000 | 0 | 0 | 0.001 | 0.001 | 0.003 | 0.037 |
| biquad_mac | 7728 | 8810 | 1.140 | 0.000 | 0.133 | 0 | 0.002 | 0 | 0.005 | 0.000 |
| fft_stages_dmac | 7253 | 9103 | 1.255 | 0.053 | 0.106 | 0 | 0.018 | 0 | 0.078 | 0.000 |
| aes128 | 93345 | 105119 | 1.126 | 0.027 | 0 | 0 | 0.074 | 0.000 | 0.010 | 0.014 |
| aes128_zk | 4873 | 5046 | 1.036 | 0.000 | 0 | 0 | 0.011 | 0.003 | 0.021 | 0.000 |
| mlkem_polymul | 76143 | 93292 | 1.225 | 0.040 | 0.153 | 0 | 0.022 | 0.000 | 0.010 | 0.000 |
| mlkem_polymul_x | 10040 | 15542 | 1.548 | 0.018 | 0 | 0.070 | 0.010 | 0.003 | 0.445 | 0.003 |
| KEM ref KeyGen | 857247 | 1206530 | 1.407 | 0.057 | 0.024 | 0 | 0.019 | 0.002 | 0.305 | 0.001 |
| KEM ref Encaps | 908380 | 1309878 | 1.442 | 0.055 | 0.038 | 0.028 | 0.019 | 0.002 | 0.300 | 0.001 |
| KEM ref Decaps | 1043092 | 1487066 | 1.426 | 0.052 | 0.048 | 0.032 | 0.020 | 0.001 | 0.271 | 0.001 |
| KEM ext KeyGen | 735908 | 1064492 | 1.447 | 0.061 | 0.001 | 0.001 | 0.017 | 0.003 | 0.363 | 0.001 |
| KEM ext Encaps | 737966 | 1090255 | 1.477 | 0.060 | 0.002 | 0.038 | 0.018 | 0.004 | 0.356 | 0.001 |
| KEM ext Decaps | 792801 | 1173519 | 1.480 | 0.058 | 0.003 | 0.047 | 0.019 | 0.004 | 0.348 | 0.001 |

![CPI by cause (stall cycles per instruction above the ideal 1.0). Simulation; data from doc/cpi_breakdown.md, the table above.](fig/dsh_cpi.svg)

Compute kernels lose little, and to hazards an extension or the compiler removes. Once the arithmetic is fast, the
data cache sets the pace: ML-KEM-512 runs at CPI 1.41 to 1.48 with 0.27 to 0.36 stall cycles per instruction on the
D side, and almost none on the I side with the 8 KB I-cache (`doc/cpi_breakdown.md`; with the 2 KB I-cache it was
CPI 1.65 to 1.77). The kernel windows here differ from the benchmark table below by up to 9%
(`fft_bitrev`) because the two documents come from different builds and data layouts.

### Benchmarks: plain RV32IMC against the extensions

Cycles for the same computation in plain C (RV32IMC) and with the extensions, from the DSP benchmark table of
`README.md` (simulation, warm caches, after the multiplier pipelining of `doc/fmax_study.md` step 1b). The ML-KEM-512
rows are whole operations with the fastest Keccak (bit-interleaved lanes with Zbkb) in both builds, re-measured on
2 Dec 2026 after step 1b (`README.md`).

<!-- data:cycles -->
| Workload | Plain kernel | Cycles | Extension kernel | Cycles | Extension used | Speed-up |
|---|---|--:|---|--:|---|--:|
| FIR, 16 taps × 64 | fir | 9409 | fir_lp | 3280 | Xbrvdsp MAC, AGU, loop | 2.87 |
| Energy, 256 samples | energy | 2848 | energy_lp | 295 | Xbrvdsp MAC, AGU, loop | 9.65 |
| Biquad, 2 sections × 256 | biquad | 15988 | biquad_mac | 8820 | Xbrvdsp MAC | 1.81 |
| FFT permutation, 64 points | fft_bitrev | 1203 | fft_bitrev_agu | 423 | Xbrvdsp bit-reversed AGU | 2.84 |
| FFT stages, 64 points | fft_stages | 10510 | fft_stages_packed | 6226 | Xbrvdsp MAC, packed halves | 1.69 |
| SHA-256, 256 B | sha256 | 26342 | sha256_zk | 14346 | Zbkb, Zknh | 1.84 |
| AES-128, 256 B (T-table C) | aes128_ttable | 21110 | aes128_zk | 5031 | Zkne | 4.20 |
| CRC-32, 256 B | crc32_table | 2834 | crc32_clmul | 681 | Zbkc | 4.16 |
| RS(255,223) syndromes | rs_syndromes | 90848 | rs_syndromes_gf | 6246 | Xbrvdsp `gfmul4` | 14.55 |
| RS Chien search | rs_chien | 50954 | rs_chien_gf | 4501 | Xbrvdsp `gfmul4` | 11.32 |
| ML-KEM forward NTT | mlkem_ntt | 23965 | mlkem_ntt_ct2 | 4041 | Xbrvdsp mod q | 5.93 |
| ML-KEM inverse NTT | mlkem_invntt | 34600 | mlkem_invntt_x2 | 4553 | Xbrvdsp mod q | 7.60 |
| ML-KEM base multiplication | mlkem_basemul | 11808 | mlkem_basemul_x | 3602 | Xbrvdsp mod q | 3.28 |
| ML-KEM polynomial product | mlkem_polymul | 94814 | mlkem_polymul_x | 15849 | Xbrvdsp mod q | 5.98 |
| ML-KEM-512 KeyGen | reference | 813225 | Xbrvdsp | 668773 | Xbrvdsp mod q | 1.22 |
| ML-KEM-512 Encaps | reference | 938981 | Xbrvdsp | 713517 | Xbrvdsp mod q | 1.32 |
| ML-KEM-512 Decaps | reference | 1119630 | Xbrvdsp | 800126 | Xbrvdsp mod q | 1.40 |

![Cycles, plain RV32IMC against the extension build, log scale. Simulation; data from README.md (DSP benchmarks and ML-KEM-512), the table above.](fig/dsh_cycles.svg)

![Speed-up of the extension build over plain RV32IMC (plain cycles / extension cycles). Simulation; computed from the table above.](fig/dsh_speedup.svg)

Whole operations gain less than kernels because Keccak (SHA-3) takes 55% to 68% of the time in the extension
build (`README.md`). The whole of ML-KEM-512 (four operations) takes 2,835,898 cycles with Xbrvdsp and the Zbkb
Keccak (8 KB I-cache and call and return prediction, simulation, `README.md`). With the 2 KB I-cache it took 2,982,301, 2.15× fewer than the original reference build's 6,406,500 measured with the same cache.

### Standard benchmarks

Performance is specified by industry-standard benchmarks at the fixed 50 MHz board clock (REQ-PERF-1 to 4,
`doc/specification.md`). Cycles, not clock rate, are the measure.

<!-- data:std -->
| Benchmark | Requirement | Result | Type | Source |
|---|---|---|---|---|
| CoreMark/MHz | At least 2.5 (default build); 3.0 should be reached (fastest build) | Partly met: 2.66 (`-O2`, meets 2.5); 3.01 (`-O3 -funroll-loops`, reaches 3.0); 8 KB I-cache and call and return prediction (2.56 and 2.91 before it; 2.53 and 2.73 with the 2 KB I-cache); no board run yet | Sim | `doc/industry_benchmarks.md`, REQ-PERF-1 |
| Embench-IoT | Speed and size scores reported (default build) | Met: speed 0.78 per MHz, size 1.20 (19 of 19 programs; 8 KB I-cache and call and return prediction; 0.75 before it, 0.59 with the 2 KB I-cache) | Sim | `doc/industry_benchmarks.md`, REQ-PERF-2 |
| ML-KEM-512 Decaps, fastest build | No more than pqm4's Cortex-M4 portable C (888,653 cycles); approach the hand-optimised 428,167 | 761,315 cycles (8 KB I-cache and call and return prediction; 762,812 before it, 800,126 with the 2 KB I-cache): under the portable-C figure, 1.78 times the hand-optimised one (Partly met) | Sim | `tests/bench/run_kem.sh`, REQ-PERF-3 |
| Slowdown gate | CI fails on an unrecorded increase in any kernel's cycles | Pending: cycles printed by every run, no gate yet | — | `doc/specification.md`, REQ-PERF-4 |

The CoreMark and Embench figures are **simulation** (Verilator, cycle-exact for the RTL; `doc/industry_benchmarks.md`);
neither has been run on the board, and the run rules ask CoreMark for at least 10 s, which takes about 1,300
iterations at 50 MHz. CoreMark's validation run passes, and a lockstep comparison with Spike matches every
instruction of the program (3,156,537 at `-O2`). Embench is scored with its own scripts, relative to its Cortex-M4
reference (1.0 per MHz), and all 19 programs pass their checks.

<!-- data:results -->
| Benchmark | Build | Result | Cycles | Type |
|---|---|--:|---|---|
| CoreMark 1.0, per MHz | `-O2` | **2.66** | 376,253 per iteration (100 iterations) | Sim |
| CoreMark 1.0, per MHz | `-O3 -funroll-loops` | **3.01** | 332,283 per iteration | Sim |
| Embench IoT 1.0, speed per MHz | `-O2`, 19 of 19 | **0.78** (geometric SD 1.51) | 39.0 at the 50 MHz board clock | Sim |
| CoreMark 1.0, per MHz, with B | `-O2 -march=..._zba_zbb_zbs` | **2.74** | 365,268 per iteration | Sim |
| CoreMark 1.0, per MHz, with B | `-O3 -funroll-loops`, with B | **3.13** | 319,265 per iteration | Sim |
| Embench IoT 1.0, speed per MHz, with B | `-O2` with B, 19 of 19 | **0.81** (geometric SD 1.53) | 40.4 at the 50 MHz board clock | Sim |
| CoreMark 1.0, per MHz, with B, Zcb, Zicond | `-O2`; `-O3 -funroll-loops` | **2.76**; **3.09** | 361,765; 323,653 per iteration; `.text` 3.3% smaller at `-O2` | Sim |
| Embench IoT 1.0, speed per MHz, with B, Zcb, Zicond | `-O2`, 19 of 19 | **0.81** (geometric SD 1.53) | 40.7 at the 50 MHz board clock | Sim |
| Embench IoT 1.0, size | `-Os`, 19 of 19 | **1.20** (geometric SD 1.17) | `.text` against the reference; smaller is better | Sim |

In the EEMBC reporting form (simulation, not a board run):

    CoreMark/MHz 1.0 : 2.66 / GCC 13.2.0 -O2 -march=rv32imac_zicsr -mabi=ilp32 / Stack, on-chip SRAM 1:1, 8 KB 2-way I-cache and 2 KB 2-way D-cache 1:1
    CoreMark/MHz 1.0 : 3.01 / GCC 13.2.0 -O3 -funroll-loops -march=rv32imac_zicsr -mabi=ilp32 / Stack, on-chip SRAM 1:1, 8 KB 2-way I-cache and 2 KB 2-way D-cache 1:1

Where the cycles go. Every lost cycle (cycles minus instructions) is charged to one cause by the core's event counters
(`doc/industry_benchmarks.md`, per CoreMark iteration, simulation):

<!-- data:coremark -->
| Cause | `-O2` | `-O3 -funroll-loops` |
|---|--:|--:|
| Jumps, calls and returns | 3,197 | 1,961 |
| Load-use | 20,335 | 20,350 |
| Conditional-branch mispredicts | 18,051 | 12,414 |
| Multiply-use | 9,396 | 72 |
| Straddle | 8,457 | 5,749 |
| I-cache misses | 237 | 5,055 |
| D-cache misses and write-buffer waits | 3,634 | 6,523 |

![CoreMark lost cycles per iteration by cause (simulation). CPI is 1.202 at -O2 and 1.186 at -O3 -funroll-loops (8 KB I-cache, call and return prediction). Data from doc/industry_benchmarks.md, the table above.](fig/dsh_coremark.svg)

At `-O2` the lost cycles are 63,307 per iteration: load-use 32%, conditional-branch mispredicts 29%, multiply-use
15%, straddles 13%, jumps, calls and returns 5%. Before call and return prediction they were 77,118, a quarter of them
jumps, calls and returns, each a three-bubble mispredict; now five in six of those are predicted. Embench scored lower (0.59) than CoreMark suggests with the 2 KB I-cache, because 55% of its lost cycles were
instruction-cache misses, worst in the soft-float and straight-line programs; the 8 KB I-cache, now the default, gives
0.75, with misses at 22% of the lost cycles, and call and return prediction 0.78.

The same cycle counts, extrapolated to the clocks of the ASIC estimate (an **extrapolation**: simulated cycles at a
tool-estimated clock, not a measurement; see ASIC estimates below). The cycles are those of the 2 KB I-cache build,
the configuration put through the chip flow; the 8 KB default has not been:

<!-- data:extrap -->
| Quantity | sky130 (88.7 MHz) | ASAP7 (781 MHz) | Type |
|---|--:|--:|---|
| CoreMark per second (2.53 per MHz, 2 KB I-cache) | about 224 | about 1,976 | Extrapolation |
| ML-KEM-512 Decaps (800,126 cycles, 2 KB I-cache) | about 9.0 ms | about 1.02 ms | Extrapolation |

### Measured on the board

<!-- data:board -->
| Measurement (50 MHz) | Result | Type | Source |
|---|---|---|---|
| Bring-up: crc32, fir, div | 32,902, 17,169 and 4,838 cycles; equal to the simulation of the same build | Board | `doc/board_bringup.md` |
| ML-KEM-512 KeyGen | 1,289,817 cycles (25.8 ms), Xbrvdsp build, seed 1, cold start; equal to simulation | Board | `doc/kem_demo.md` |
| ML-KEM-512 Encaps | 1,311,253 cycles (26.2 ms); equal to simulation | Board | `doc/kem_demo.md` |
| ML-KEM-512 Decaps | 1,397,493 cycles (27.9 ms); equal to simulation | Board | `doc/kem_demo.md` |
| STFT, Xbrvdsp build | 512-point frame: 121,475 to 123,543 cycles, 74–75% CPU, 305 frames/s, 0 dropped | Board | `doc/stft_demo.md` |
| STFT, plain build | 168,306 and 169,377 cycles per frame, 102% CPU, frames dropped | Board | `doc/stft_demo.md` |
| Secure-boot ROM | 0xc32b (49,963) cycles for the genuine and the tampered image | Board | `doc/secure_boot.md` |

The board's ML-KEM image uses the plain-C Keccak with 64-bit lanes (`fpga/kem/build.sh`), so its counts match the CPI
runs above (within 0.5%) rather than the faster benchmark table. Its reference-C build has not been run on the board.

## Implementation results

### FPGA: Artix-7 xc7a100t-1 (Nexys A7-100T)

<!-- data:fpga -->
| Item | Value | Type | Source |
|---|---|---|---|
| Tool, part | Vivado 2025.2, xc7a100tcsg324-1 | — | `README.md`, FPGA results |
| Board clock | 50 MHz, fixed (REQ-FPGA-2, met): every board build meets timing, setup slack +0.220 ns (soak with the dashboard) to +1.685 ns (bring-up); with Zcb, Zicond, the B extension, the 8 KB I-cache and call and return prediction the board-top build has +1.464 ns and the soak build +1.351 ns with the counters counted one cycle late, above the +0.5 ns of REQ-FPGA-5 (+1.960 and +1.079 ns without Zcb and Zicond; +1.110 and +0.263 ns without the late count; +1.540 and +0.672 ns before both), the other builds not yet rebuilt | Tool | `doc/specification.md`, `doc/board_bringup.md` |
| Fmax, out of context (a characteristic) | 65.6 MHz (WNS −5.24 ns, 5 Dec 2026, after the read-only CSR fix: a tie inside the noise) and before it 66.1 MHz (WNS −5.13 ns at a 10 ns constraint, with Zcb and Zicond on the counters counted one cycle late, 4 Dec 2026; 66.0 MHz (WNS −5.16 ns) without Zcb and Zicond, 3 Dec 2026; 58.2 MHz (WNS −7.20 ns) with the B extension before the late count; main re-run in the same session: 57.7 MHz; 8 KB I-cache and call and return prediction; 60.0 MHz before the B extension, 57.2 MHz before call and return prediction and 58.7 MHz with the 2 KB I-cache, the same path, inside the ±1.5 MHz run-to-run noise) | Tool | `README.md`, `doc/fmax_study.md` |
| LUTs | 15,684 of 63,400 (24.7%) | Tool | `doc/fmax_study.md` |
| Registers | 10,954 of 126,800 (8.6%) | Tool | `doc/fmax_study.md` |
| DSP48E1 | 17 of 240 | Tool | `doc/fmax_study.md` |
| Block RAM (36 Kb tiles) | 11: 8 for the 32 KB SRAM, 3 for the 8 KB I-cache | Tool | `README.md`, FPGA results |
| Power, vectorless, out of context at the 10 ns constraint | 236 mW (151 mW dynamic, 85 mW static; 240 mW without Zcb and Zicond, 271 mW with Zcb and Zicond before the late count, 285 mW before the B extension, 266 mW for main re-run in the same session); default toggle rates | Tool | `README.md`, FPGA results |
| Board build | 128 KB SRAM, 50 MHz: 10,580 LUTs, 34 BRAM tiles, 16 DSP48; WNS +1.685 ns | Tool | `doc/board_bringup.md` |
| Board build power | 0.287 W (0.169 W dynamic, 0.118 W static), Tj 43.8 °C, at 40 °C still air | Tool | `doc/board_bringup.md` |
| Dashboard build power | 0.411 W (with the VGA dashboard, 74.25 MHz pixel clock) | Tool | `doc/board_bringup.md` |
| Soak build at a 10 ns constraint (measurement set-up) | WNS −7.404 ns, about 57 MHz (one run, not committed) | Tool | `doc/fmax_study.md` |

The worst FPGA path is the redirect and counter loop: the forwarding compare, branch resolution, the BTB target,
the hardware-loop compare and the clock enable of a 64-bit event counter (22 logic levels, 16.8 ns, 74% routing;
`README.md`).
It sets the timing margin at 50 MHz, which REQ-FPGA-5 requires to be at least +0.5 ns; two builds are below it
(board top +0.349 ns, soak with the dashboard +0.220 ns). `doc/fmax_study.md` holds the plan (registered forwarding
selects, counters split with a registered carry, control-set reduction), now aimed at margin rather than a higher
clock. Step 1a's counter part is built (3 Dec 2026: board top +1.960 ns, soak +1.079 ns, out-of-context Fmax 66.0 MHz, tool estimates); the redirect part is next.

The requirement status, copied from the specification at build time:

@@table doc/specification.md "FPGA implementation" 1@@

### ASIC estimates: sky130 and ASAP7

The core alone (`brv32p_core`, every extension, without the caches, bus and SRAM) through OpenROAD-flow-scripts to a
routed layout. **Every figure in this table is a tool estimate** (`doc/asic_estimate.md`), not a silicon measurement.

<!-- data:asic -->
| Item | sky130 (130 nm) | ASAP7 (7 nm, predictive) | Type |
|---|---|---|---|
| Corner | TT, 25 °C, 1.80 V | FF (the flow's default) | — |
| Standard-cell area | 0.711 mm² (76,295 cells), about 190 kGE | 0.0111 mm² (89,880 cells) | Tool estimate |
| Flip-flops | 8,373 | 8,373 | Tool estimate |
| Constraint, worst slack | 10 ns, −1.28 ns | 1,000 ps, −280 ps | Tool estimate |
| Clock reached | 88.7 MHz | 781 MHz | Tool estimate |
| DRC, antenna violations | 0 and 0 | 0 and 0 | Tool estimate |
| Energy/product, reference C | 99.4 µJ | 3.42 µJ | Tool estimate |
| Energy/product, mod-q kernels | 14.4 µJ (6.9× less) | 0.51 µJ (6.7× less) | Tool estimate |

Energy per product uses switching activity from an xsim simulation of the polynomial-product program, applied to
8,235 of the 8,373 flip-flops (98.4%; `doc/asic_estimate.md`). The worst path on both kits is the
mod-q unit's MEM stage. A third of the core's sky130 area is the branch predictor's tables, which a chip would hold
in a register-file macro (`doc/asic_estimate.md`). The clock reached is reported as a characteristic of each kit.
REQ-ASIC-2 asks for the clock, the area and the standard benchmarks per kit; the benchmarks at these clocks are
extrapolations (table in Standard benchmarks above): about 224 CoreMark and Decaps in about 9.0 ms on sky130, about
1,976 CoreMark and Decaps in about 1.02 ms on ASAP7. The requirement status:

@@table doc/specification.md "ASIC estimate on open process kits" 1@@

Next (`doc/asic_estimate.md`): clock gating for idle units, the BTB and register file as macros, slow-corner timing on
sky130 and ASAP7 at its typical corner.

## Security features

<!-- data:security -->
| Feature | What is done | Type | Source |
|---|---|---|---|
| Constant-time Decaps | Valid and tampered ciphertexts take equal cycles: on the board for 6 keys (seed 1: 1,397,493; seeds 2–6: 1,397,620 to 1,481,245, varying with the key, not the ciphertext); in simulation zero spread for the reference C (1,717,973) and Xbrvdsp (1,395,112) builds; a deliberately leaky compare spreads by 7,359 cycles, so the test can fail | Board, Sim | `doc/constant_time.md` |
| Zkt timing | Zkne AES takes 5,018 cycles for both keys and plaintexts; `gfmul4` syndromes 6,221 for both words; the T-table AES and log-table syndromes do not | Sim | `README.md` |
| Masked Decaps | Secret shares through the products and inverse NTT, masked decode and compare; cost +29.4% (reference C, 2,222,757 cycles) and +34.7% (Xbrvdsp, 1,878,826); zero cycle spread | Sim | `doc/masked_mlkem.md` |
| Leakage (TVLA) | In a Hamming-distance model of the RTL: the first masked build failed (largest \|t\| 18.8 and 199.3); after separating the shares in the pipeline it passes (3.9 and 3.5 against 4.5); unmasked and broken-mask builds fail; second order fails as expected (31.5) | Sim | `doc/leakage_assessment.md` |
| Secure boot | ROM hashes the image with Zknh; the fuse block compares in hardware; the fetch gate blocks code outside the ROM until BOOTED. Board: genuine image booted, one-bit-flipped image refused; fuse block and gate properties proved with sby | Board, Sim | `doc/secure_boot.md` |
| Zkr entropy | `seed` CSR with BIST, WAIT, ES16, DEAD; repetition-count and adaptive-proportion tests take a failed source to DEAD until reset; DEAD sticky and the access rules proved unbounded | Sim | `doc/entropy_source.md` |

What these do not cover, stated plainly:

- Constant time is checked in cycles only, not power or electromagnetic emission; the reference-C build was not run
  on the board.
- The leakage results are from a simulated power model with placeholder noise and no glitches; no board power trace
  has been taken. Keccak is not masked, and the message is recombined before the hashes.
- Secure boot compares a digest, not a signature; there is no rollback protection, and the "fuse" is a build-time
  parameter, not one-time-programmable memory.
- The Zkr ring-oscillator source has not run on a board, so no min-entropy figure exists. The ML-KEM board demo takes
  its seeds from the host.

## Software support

| Item | Status | Source |
|---|---|---|
| GCC | `riscv64-unknown-elf-gcc -march=rv32imc_zicsr -mabi=ilp32`; Zk kernels add `_zbkb_zbkc_zbkx_zknh_zkne_zknd`; Xbrvdsp instructions through `.insn` macros (the assembler does not know them) | `tests/bench/run_bench.sh`, `tests/bench/gf256_x.c` |
| Spike | Reference for lockstep, run with `--priv=m`; an Xbrvdsp model (`tools/spike_xbrvdsp/`) and a patch that keeps a single hart's LR reservation (`tools/spike_patches/`) | `README.md` |
| QEMU | A machine model of the SoC (`-M brv32p`) in the separate repository QEMU_BRV32P; one FreeRTOS ELF gives the same result on QEMU and on the RTL (cycle counts are not compared) | `doc/rtos.md` |
| FreeRTOS | Kernel V11.3.3 unmodified, machine-mode RISC-V port, tick from the SoC timer, DSP state saved in the context; context switch 368 cycles (268 without the DSP state), simulation; not yet run on the board | `doc/rtos.md` |
| Linux | Boots to a shell on a Linux-capable variant of the QEMU model (stage 1); does not boot on the RTL, which has no MMU (REQ-SW-4 Pending) | `README.md`, `doc/specification.md` |
| Bare metal | Benchmarks, firmware and board programs in C and assembly; the board loads programs over JTAG or a UART loader | `doc/board_bringup.md`, `doc/board_soak.md` |

## Verification summary

The verification plan and its status are in **BRV32P-VP**; this is the short form.

<!-- data:verif -->
| Layer | Result | Type | Source |
|---|---|---|---|
| ISA and directed tests, lockstep | 147 of 147 (instruction by instruction: pc, encoding, register write, store) | Sim | `doc/fmax_study.md`, verification |
| riscv-formal | 115 of 115 checks pass to depth 12–28; multiply and divide are stand-ins | Formal | `doc/specification.md`, REQ-ISA-4 |
| AXI and D-cache proofs | Fabric unbounded; D-cache one tracked word to a bounded depth | Formal | `doc/verification/01-formal.md` |
| Random programs | 40 seeds on every pull request, more nightly | Sim | `doc/verification/02-random-and-coverage.md` |
| Unit and pyuvm benches | All pass; 376 of 376 coverage bins; 211 of 218 seeded faults killed | Sim | `doc/verification/03-cocotb-pyuvm.md` |
| UVM 1.2 bench (xsim) | 56 of 56 runs; 72,086 instructions match Spike; 1,164 interrupts checked | Sim | `doc/verification/04-uvm.md` |
| Board soak | 431,759 random programs against Spike, 21.7 billion instructions, 19.5 million interrupts; 0 mismatches outside a documented Spike reservation artefact | Board | `doc/board_soak.md` |

Bugs found by these checks, each fixed with a test that fails on the old core, are listed in `README.md` ("Bugs found
and fixed"); notable ones are in the Errata section below.

## Known limitations and errata

### Limitations by design

| ID | Limitation | Effect | Source |
|---|---|---|---|
| L1 | Machine mode only; no MMU or PMP | No Linux on the RTL; no isolation between programs | `README.md`, REQ-ISA-5 |
| L2 | Misaligned loads and stores trap | Software handles cause 4 and 6 | `README.md` |
| L3 | `mtvec` direct mode only | One trap entry point (MODE reads 0) | `rtl/core/csr.v` |
| L4 | One external interrupt line (GPIO OR UART); no hardware nesting | The handler reads both blocks | `README.md` |
| L5 | AXI4-Lite single-beat, one shared fabric | A fill is one transaction per word; fetch fills and stores contend | `README.md` |
| L6 | Address decode is partial | Unmapped addresses alias SRAM or GPIO; no bus error | `README.md` |
| L7 | Return-address stack of 4 entries; a 64-entry BTB shared by branches and jumps | Calls nested deeper than 4 mispredict the outer returns; programs with very large code (Embench `nsichneu`) still miss on jumps | `doc/branch_prediction.md` |
| L8 | Cache ways and line size fixed in the logic | Only the number of sets is a parameter | `doc/cache_sweeps.md` |
| L9 | No `time` CSR, no `mcounteren` | Zicntr is partial | `doc/performance_counters.md` |
| L10 | No debug module | No JTAG debugging of running code | — |

### Errata and open items

| ID | Item | Status | Next |
|---|---|---|---|
| E1 | `WFI` raises illegal instruction; the privileged specification requires it in M-mode (a no-op is allowed). The FreeRTOS idle task spins instead | Open | Decode `WFI` as a no-op (`doc/rtos.md`) |
| E2 | `mtval` is 0 for an illegal instruction (Spike reports the encoding); lockstep does not compare CSRs | Open | Write the encoding to `mtval` |
| E3 | The UART receive interrupt has no enable bit (it is `rx_valid` itself) | Open | Add an enable (`doc/rtos.md`) |
| E4 | GPIO interrupt untested (REQ-INT-4) | Pending | A directed test |
| E5 | Timing margin at 50 MHz was below +0.5 ns in two board builds (+0.220 ns and +0.349 ns); now every board build has at least +0.5 ns (5 Dec 2026, main f6206cd, Vivado tool estimates, one run each): board top +1.238 ns, soak +1.397 ns, STFT +1.885 ns, STFT with the test harness +1.620 ns, dashboard with the test harness +1.937 ns, ML-KEM +1.238 ns (the board top's netlist with another program) and secure boot +0.907 ns (REQ-FPGA-5) | Met | Step 1a of `doc/fmax_study.md` (the redirect part), aimed at keeping the margin |
| E6 | CoreMark 2.66 per MHz (3.01 at `-O3 -funroll-loops`, the 3.0 target reached in simulation) and Embench-IoT measured in simulation only, no board run; no CI gate on benchmark cycles (REQ-PERF-1, 4) | Partly met, Pending | The CoreMark board run, then a CI job against a committed baseline |
| E7 | STFT demo: 74–75% CPU on the board against the 60% budget (`doc/stft_demo.md`, R5) | Not met | A real-input FFT, one interleaved twiddle table (`doc/stft_demo.md`) |
| E8 | riscv-formal bounded at depth 12–28; SC.W has no formal spec; no I-cache proof | Partly met | `doc/verification/01-formal.md` |
| E9 | The directed-test mutant claim cannot be reproduced from the repository (REQ-VER-4) | Partly met | Commit the mutant list and log |
| E10 | Zkr ring-oscillator source not run on a board; no min-entropy figure | Partly met | SP 800-90B estimators on board data |
| E11 | Board power is a tool estimate only (REQ-FPGA-3) | Partly met | A board measurement |
| E12 | Linux on the RTL (REQ-SW-4) | Pending | Needs an MMU |

#### Potential future improvements

In the order planned, each chosen by what it is measured to gain and kept within the 50 MHz board clock:

1. WFI legal and unimplemented CSRs trapping (E1), then the RISC-V architectural tests (RISCOF) as a pass table.
2. Keccak acceleration: Keccak is about half of Decaps; a Keccak unit is estimated at about 2.4× on the whole ML-KEM
   build (`doc/lattice_crypto.md`, an estimate).
3. Memory protection and User mode (PMP or ePMP), the standard `mtime` timer and interrupt controller.
4. A RISC-V Debug Module (GDB, OpenOCD) and RISC-V Efficient Trace over the board's Ethernet.
5. Security evidence to standard methods: 100,000-trace leakage tests, SP 800-90B on board samples, simulated fault
   injection on the secure-boot and Decaps compares.
6. Linux in stages, and a measured comparison with a vendor soft core.

#### What it would take to use this core in a real product

The core is verified more deeply than most hobby cores; a product would also need:

| Area | Needed |
|---|---|
| Software | Upstream compiler support for the custom instructions (today `.insn`), a board support package, more RTOS ports |
| Debug, isolation, platform | A standard debug interface and trace; User mode and memory protection; the standard timer and interrupt controllers |
| Compliance and verification | A published architectural-test pass; code-coverage closure with reviewed exclusions; a commercial simulator |
| Physical design | Sign-off at every corner, SRAM macros, clock gating, scan for manufacturing test, ECC or parity where needed |
| Security assurance | Fault and side-channel testing on silicon; certification (for example Common Criteria or SESIP) by an accredited lab |
| Maintenance | Versioned releases, a FuseSoC core file, an issue tracker answered over years, a contribution policy |

#### Fixed in this release (selected)

| Found by | Bug | Fix |
|---|---|---|
| Board soak, seed 78 | A divide predicted as a taken branch (a stale BTB entry from an earlier program) never retired | The non-branch mispredict waits until the divide leaves EX; test `btb_alias_div` |
| sby proof | The AXI fabric re-offered AW, W and AR after the handshake | Each beat offered until its handshake only |
| Random streams, seed 1 | A CSR write immediately before `mret` was lost | Both take effect; `mepc` forwards the written value |
| Exhaustive unit bench | 1,633 reserved compressed encodings executed instead of trapping | Each reserved form raises illegal instruction |
| Unit bench | `mstatus.MPP` read 0 | MPP reads `0b11` |
| Pipeline-trace review | FENCE.I lost during an I-cache fill | The I-cache honours invalidate in that state |

Source: `README.md`, "Bugs found and fixed"; `doc/board_soak.md`.

## Deliverables and getting the source

The repository is public: `github.com/BrendanJamesLynskey/BRV32P_RISCV_Core`. The project site is
`brv32p-riscv-core.vercel.app`.

| Path | Contents |
|---|---|
| `rtl/core/`, `rtl/cache/`, `rtl/bus/`, `rtl/periph/`, `rtl/pkg/` | The core, caches, AXI4-Lite fabric, peripherals and shared definitions (Verilog-2001) |
| `rtl/brv32p_soc.v` | The SoC top level |
| `rtl/board/`, `board/`, `scripts/` | Nexys A7 top level, constraints, Vivado scripts, board tools |
| `tb/`, `cocotb/`, `tests/` | Testbenches, ISA/directed/random/formal/unit/UVM tests, benchmarks |
| `asic/` | Open-PDK ASIC flow scripts and reports |
| `rtos/`, `fpga/`, `firmware/` | FreeRTOS port and demo; board demos (ML-KEM, secure boot, audio); SoC test firmware |
| `tools/` | Spike Xbrvdsp model and patch, coverage tool, document build |
| `doc/` | Specification, design, verification and results documents; `doc/formal/` holds this document set |

**Licence.** Apache License 2.0 (`LICENSE`). Third-party files keep their own licences, listed in `NOTICE`:
riscv-formal (ISC), FreeRTOS-Kernel (MIT, `third_party/FreeRTOS-Kernel/LICENSE.md`) and the Digilent constraint file
(`board/nexys_a7/LICENSE-digilent-xdc.txt`).

**Build and run.**

```
# Simulation (Icarus Verilog 10.1 or later)
iverilog -g2005 -o sim_brv32p -I rtl/pkg -I rtl/core rtl/core/*.v rtl/cache/*.v \
  rtl/bus/axi_interconnect.v rtl/bus/axi_sram.v rtl/bus/axi_periph_bridge.v \
  rtl/periph/*.v rtl/brv32p_soc.v tb/tb_brv32p_soc.v
cp firmware/firmware.hex . && vvp sim_brv32p

tests/isa/run_isa.sh                  # ISA tests (SPIKE=/path/to/spike for lockstep)
tests/bench/run_bench.sh              # DSP and crypto benchmarks, lockstep, report
tests/bench/run_kem.sh                # ML-KEM-512, reference and Xbrvdsp builds
tests/formal/run_subset.sh            # riscv-formal subset and SVA proofs
scripts/lint.sh                       # Verilator -Wall lint
asic/run_orfs.sh sky130hd             # ASIC flow (also asap7)
```

The board build and loading procedure are in `doc/board_bringup.md`; the ten-minute board demonstration is in
`doc/demo_runbook.md`.

## References

| Reference | Document |
|---|---|
| BRV32P-RS | BRV32P Requirements Specification (`doc/formal/BRV32P-RS.md`) |
| BRV32P-DS | BRV32P Design Specification (`doc/formal/BRV32P-DS.md`) |
| BRV32P-VP | BRV32P Verification Plan (`doc/formal/BRV32P-VP.md`) |
| Specification | `doc/specification.md` |
| Results documents | `README.md`; `doc/cpi_breakdown.md`, `doc/fmax_study.md`, `doc/asic_estimate.md`, `doc/board_bringup.md`, `doc/kem_demo.md`, `doc/constant_time.md`, `doc/board_soak.md`, `doc/stft_demo.md`, `doc/secure_boot.md`, `doc/entropy_source.md`, `doc/masked_mlkem.md`, `doc/leakage_assessment.md`, `doc/rtos.md`, `doc/cache_sweeps.md`, `doc/branch_prediction.md`, `doc/performance_counters.md`, `doc/a_extension.md`, `doc/dsp_extension.md`, `doc/crypto_extensions.md`, `doc/finite_fields.md`, `doc/lattice_crypto.md`, `doc/verification/` |
| RISC-V unprivileged ISA | The RISC-V Instruction Set Manual, Volume I: Unprivileged Architecture (version 20191213 and the ratified Zk scalar-cryptography extensions, v1.0.1) |
| RISC-V privileged ISA | The RISC-V Instruction Set Manual, Volume II: Privileged Architecture |
| AXI4-Lite | AMBA AXI and ACE Protocol Specification, AXI4-Lite interface |
| ML-KEM | NIST FIPS 203, Module-Lattice-Based Key-Encapsulation Mechanism Standard (2024) |
| SHA-2, SHA-3, AES | NIST FIPS 180-4, FIPS 202, FIPS 197 |
| Entropy sources | NIST SP 800-90B |
| Test vector leakage assessment | ISO/IEC 17825 (TVLA method) |

## Terms and abbreviations

| Term | Meaning |
|---|---|
| AGU | Address generation unit (Xbrvdsp address registers `ar0`–`ar3`) |
| AMO | Atomic memory operation (A extension) |
| BHT, BTB | Branch history table, branch target buffer |
| CPI, IPC | Cycles per instruction, instructions per cycle |
| CTS | Clock-tree synthesis |
| Decaps, Encaps, KeyGen | The three ML-KEM operations |
| DSP48 | The Artix-7 multiply-accumulate slice |
| Lockstep | Running the same program on the RTL and on Spike and comparing every retired instruction |
| MAC | Multiply-accumulate |
| ML-KEM | Module-Lattice Key-Encapsulation Mechanism (FIPS 203) |
| NTT | Number-theoretic transform |
| OOC | Out of context (synthesis and implementation of a design without its board pins) |
| RVFI | RISC-V Formal Interface |
| Soak | Long randomised run on the board, every program checked against Spike |
| Spike | The RISC-V reference instruction-set simulator |
| TVLA | Test vector leakage assessment (fixed-versus-random Welch t-test) |
| WNS | Worst negative slack |
| Xbrvdsp | This core's custom extension |
| Zkr, Zkt, Zkn | RISC-V entropy source, data-independent timing, and NIST-algorithm-suite extensions |

## Document control

| Revision | Date | Author | Description |
|---|---|---|---|
| 1.0 | 2026-12-03 | Brendan Lynskey | First issue of the formal document set |
