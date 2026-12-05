---
title: BRV32P Design Specification
docnum: BRV32P-DS
revision: 1.0
date: 2026-12-03
status: Released
abstract: The micro-architecture specification of the BRV32P core and SoC: a five-stage in-order RV32IMAC pipeline with the ratified scalar-cryptography extensions and the custom Xbrvdsp extension (multiply-accumulate, address generators, hardware loop, GF(2⁸) and ML-KEM mod-q arithmetic), two-way instruction and data caches, an AXI4-Lite fabric, SRAM, peripherals, a secure-boot fuse block, a Zkr entropy source and an in-FPGA test harness. It describes every block's function, interface, latency and the reasons for its design, with the hazard rules, memory map, register maps, encodings and CSR map, so that an engineer new to the design can understand and modify it.
---

## Document control

| Revision | Date | Author | Change |
|---|---|---|---|
| 1.0 | 2026-12-03 | Brendan Lynskey | First issue of the formal document set |

This document is built from `doc/formal/BRV32P-DS.md` by `tools/docs/build_docs.py`. Tables marked as copied are
inserted at build time from the extension documents named beside them, so the encodings here cannot drift from
those documents. The RTL is the final authority: where a figure in this document and the RTL disagree, the RTL is
right and this document has a defect.

Labels used for every number:

| Label | Meaning |
|---|---|
| **Board** | Measured on the Digilent Nexys A7-100T (Artix-7 xc7a100t). |
| **Simulation** | Measured in RTL simulation (Icarus Verilog, Verilator or xsim). |
| **Tool estimate** | Reported by an implementation tool (Vivado, or the open ASIC flow); not a silicon or board measurement. |

## Introduction

### Purpose

This is the design (micro-architecture) specification of BRV32P. It says how the design meets the requirements of
the Requirements Specification (BRV32P-RS): what each block does, how the blocks connect, what each costs in cycles,
and why each was built the way it was. It is written for an engineer who has to understand, extend or re-implement
the design. The Verification Plan (BRV32P-VP) says how the design is checked; the Datasheet (BRV32P-DSH) summarises
its features and results.

### Scope

In scope: the RTL under `rtl/` of the repository, that is the core (`rtl/core`), the caches (`rtl/cache`), the bus
(`rtl/bus`), the peripherals (`rtl/periph`), the SoC top level (`rtl/brv32p_soc.v`), the shared definitions
(`rtl/pkg`), and the board top level (`rtl/board/nexys_a7_top.v`) as far as it wraps the SoC. The board's
demonstration blocks (the spectrogram and the counter dashboard) are described only at their interface.

Out of scope: software (boot ROM, benchmarks, ML-KEM, FreeRTOS), the verification environments, and the build
scripts, except where they fix a design parameter.

### References

| Ref. | Document | What it gives |
|---|---|---|
| [RS] | `doc/formal/BRV32P-RS.md`, from `doc/specification.md` | The requirements, their acceptance criteria and status |
| [VP] | `doc/formal/BRV32P-VP.md`, from `doc/verification/` | How the design is verified |
| [DSH] | `doc/formal/BRV32P-DSH.md` | Datasheet: features and key figures |
| [DR] | `doc/BRV32P_Design_Report.md` | The original design report; where it differs from this document, this document and the RTL are current |
| [DSP] | `doc/dsp_extension.md` | Xbrvdsp: accumulator, address generators, hardware loop, saturating and packed instructions |
| [FF] | `doc/finite_fields.md` | The GF(2⁸) instructions |
| [LC] | `doc/lattice_crypto.md` | The mod-q instructions and ML-KEM |
| [ZK] | `doc/crypto_extensions.md` | Zbkb, Zbkc, Zbkx, Zknh, Zkne, Zknd and the Zkt check |
| [AX] | `doc/a_extension.md` | The A extension |
| [BX] | `doc/b_extension.md` | The B extension: Zba, Zbb, Zbs |
| [ZB2] | `doc/zcb_zicond.md` | Zcb and Zicond |
| [ES] | `doc/entropy_source.md` | The Zkr entropy source |
| [PC] | `doc/performance_counters.md` | Zicntr and Zihpm counters |
| [CPI] | `doc/cpi_breakdown.md` | Where the cycles go; the cost of each hazard, measured |
| [BP] | `doc/branch_prediction.md` | The five predictor kinds, measured |
| [CS] | `doc/cache_sweeps.md` | Cache size sweeps and measured miss penalties |
| [PT] | `doc/pipeline_trace.md` | The pipeline trace and the stage-register rules |
| [SB] | `doc/secure_boot.md` | Secure boot |
| [TH] | `doc/test_harness.md` | The in-FPGA test harness |
| [FM] | `doc/fmax_study.md` | Timing measurements, the critical paths, and the plan for timing margin at the 50 MHz board clock |
| [ASIC] | `doc/asic_estimate.md` | The sky130 and ASAP7 estimates |
| [RM] | `README.md` | FPGA results, the history of the critical path, the memory map |
| [ISA] | The RISC-V Instruction Set Manual, Volume I: Unprivileged ISA (ratified RV32I, M, A, C, Zicsr, Zifencei, Zicntr, Zihpm) | The base and standard extensions |
| [PRIV] | The RISC-V Instruction Set Manual, Volume II: Privileged Architecture | Machine mode, traps, CSRs |
| [SCR] | RISC-V Scalar Cryptography Extensions, version 1.0 (Zbkb, Zbkc, Zbkx, Zknd, Zkne, Zknh, Zkr, Zkt) | The scalar-crypto encodings, `seed` and the timing rules |
| [AXI] | AMBA AXI Protocol Specification, IHI 0022, the AXI4-Lite subset | The bus protocol |
| [FIPS203] | NIST FIPS 203, Module-Lattice-Based Key-Encapsulation Mechanism Standard (ML-KEM) | q = 3329 and the NTT the mod-q unit serves |
| [SP90B] | NIST SP 800-90B, Recommendation for the Entropy Sources Used for Random Bit Generation | The health tests of the entropy source |

### Terms and abbreviations

| Term | Meaning |
|---|---|
| acc | The 40-bit accumulator of the Xbrvdsp multiply-accumulate unit |
| AGU | Address-generation unit: the four Xbrvdsp address registers `ar0`–`ar3` |
| AMO | Atomic memory operation (A extension) |
| BHT, BTB | Branch history table (direction counters); branch target buffer (targets) |
| bubble | A pipeline slot that holds no instruction (a NOP with `valid` clear) |
| CPI | Cycles per instruction |
| CSR | Control and status register |
| custom-0, custom-1 | The RISC-V major opcodes reserved for custom extensions, `0001011` and `0101011` |
| ES16, BIST, WAIT, DEAD | The four states of the Zkr `seed` CSR |
| flush | Turning a pipeline register's contents into a bubble |
| forwarding | Passing a result to a later instruction before it is written to the register file |
| IF1, IF2 | The two fetch stages: the I-cache block-RAM read, then the tag compare and alignment |
| LR, SC | Load-reserved and store-conditional |
| mispredict | A branch or jump whose direction or target differs from what fetch followed |
| ML-KEM | The module-lattice key-encapsulation mechanism of FIPS 203 |
| OOC | Out of context: the SoC implemented alone, without the board's pins |
| q, q′, ζ | The modulus, −q⁻¹ mod 2¹⁶, and the NTT twiddle factor of the mod-q unit |
| redirect | A change of the fetch address from a later stage: a mispredict, a trap, MRET or FENCE.I |
| RVC | The compressed (16-bit) instructions of the C extension |
| stall | Holding a pipeline register so that it keeps its contents |
| straddle | A 32-bit instruction whose two halves lie in two different memory words |
| WNS | Worst negative slack |
| Xbrvdsp | The project's own custom extension (DSP, finite fields, mod-q arithmetic) |
| Zk* | The ratified scalar-cryptography extensions |

## Top level

### SoC block diagram

![BRV32P SoC: the core, the two caches, the AXI4-Lite fabric, the SRAM, the peripheral bridge and its peripherals, and the board-level blocks that attach to the SoC's ports. Structure drawn from rtl/brv32p_soc.v and rtl/board/nexys_a7_top.v.](fig/ds_soc.svg)

The SoC (`brv32p_soc`) is one clock domain. The core issues instruction fetches to the I-cache and data accesses to
the D-cache. The caches are the two masters of a small AXI4-Lite interconnect, whose two slaves are the unified SRAM
and a bridge to the peripherals. Everything with address bits [31:28] = `0x2` goes to the bridge and is never cached;
every other address reaches the SRAM. The secure-boot fuse block sits on the bridge, and its `booted` output opens an
optional gate on the I-cache's memory requests. The board top level adds the clock generator, the hardware
dashboard, the spectrogram blocks and the test harness, all outside the SoC.

### Module hierarchy

Instance names in brackets; a block followed by a condition in braces is present only when that parameter selects it. The entropy source is the ring oscillators with `` `define BRV32P_ENTROPY_RO `` and the simulation model otherwise.

```
nexys_a7_top                rtl/board/nexys_a7_top.v (board top level)
├── board_clk   [u_clk]     MMCM 100 -> 50 MHz, reset synchroniser
├── brv32p_soc  [u_soc]     rtl/brv32p_soc.v
│   ├── brv32p_core [u_core]           rtl/core/brv32p_core.v
│   │   ├── compressed_decoder [u_cdec]   RVC expander (IF2)
│   │   ├── branch_predictor [u_bp]       BHT + BTB + return-address stack, BP_KIND 0..4
│   │   ├── decoder [u_decoder]           44-bit control bundle
│   │   ├── regfile [u_regfile]           32 x 32, 2 read, 1 write
│   │   ├── alu [u_alu]
│   │   ├── muldiv [u_muldiv]             divider (multiply is in MEM)
│   │   ├── dsp_unit [u_dsp]              acc, MAC, saturating, packed
│   │   ├── gf_unit [u_gf]                packed GF(2^8) multiply
│   │   ├── zk_unit [u_zk]                Zba, Zbb, Zbs, Zicond, Zbkb, Zbkc, Zbkx, Zkn*
│   │   ├── agu [u_agu]                   address registers ar0..ar3
│   │   ├── loop_unit [u_loop]            hardware loop
│   │   ├── mq_unit [u_mq]                mod-q arithmetic
│   │   │   └── mq_finish x 2 [u_fin_lo, u_fin_hi]
│   │   ├── perf_events [u_perf]          cause of each lost cycle
│   │   ├── zkr_entropy [u_entropy]       Zkr seed source
│   │   │   ├── zkr_ro_source or zkr_noise_model [u_src]
│   │   │   └── zkr_health [u_health]
│   │   ├── csr [u_csr]
│   │   └── hazard_unit [u_hazard]
│   ├── icache [u_icache], dcache [u_dcache]     rtl/cache/
│   ├── axi_interconnect [u_axi]                 rtl/bus/
│   ├── axi_sram [u_sram]
│   ├── axi_periph_bridge [u_pbridge]
│   ├── gpio [u_gpio], uart [u_uart], timer [u_timer]   rtl/periph/
│   ├── secboot_gate [g_gate.u_gate]             {SECBOOT_GATE = 1}
│   └── secboot_fuse [u_fuse]
├── test_harness [u_th]                          {HARNESS_EN = 1}
├── dash_core, pix_clk, vga_dash (dash_text, font_rom)   {DASH_EN = 1}
└── stft_hw (stft_audio, stft_wf, stft_vga, stft_cmap)   {STFT = 1}
```

### Top-level ports

The ports of `brv32p_soc` (all synchronous to `clk` except `rst_n`):

| Port | Dir. | Width | Function |
|---|---|---|---|
| `clk` | in | 1 | The only clock |
| `rst_n` | in | 1 | Asynchronous, active-low reset (the board releases it synchronously) |
| `gpio_in` | in | 32 | GPIO inputs (synchronised inside `gpio`) |
| `gpio_out` | out | 32 | GPIO outputs, `data_out & dir` |
| `uart_rx` | in | 1 | UART receive (synchronised inside `uart`) |
| `uart_tx` | out | 1 | UART transmit, idle high |
| `dash_addr`, `dash_wr`, `dash_wdata` | out | 8, 1, 32 | Bridge slot 4 (`0x2000_0400`): write-only text registers for the dashboard |
| `perf_cnt` | out | 480 | `minstret` and `mhpmcounter3`–`16`, low 32 bits each, for the dashboard and the harness snapshot |
| `boot_status` | out | 2 | Secure boot: 0 running, 1 booted, 2 refused |
| `x_slot`, `x_addr`, `x_rd`, `x_wr`, `x_wdata`, `x_rdata` | out/in | 3, 8, 1, 1, 32, 32 | Bridge slots 5–7 (`0x2000_0500`–`0x2000_07FF`): a generic register bus for board blocks |
| `h_addr`, `h_rd`, `h_wr`, `h_wdata`, `h_rdata` | out/in | 8, 1, 1, 32, 32 | Bridge slot 8 (`0x2000_0800`): the test harness; `h_rdata` is tied low without it |

The read data of the extension and harness slots is combinational, like that of the internal peripherals: the bridge
samples it in the cycle after the address phase.

The core's own ports, for re-use of `brv32p_core` without the SoC:

| Group | Ports | Notes |
|---|---|---|
| Instruction memory | `imem_addr[31:0]`, `imem_rd` out; `imem_rdata[31:0]`, `imem_ready` in | `imem_addr` is the word wanted in the **next** cycle (the I-cache reads block RAM a cycle ahead) |
| Data memory | `dmem_addr`, `dmem_rd`, `dmem_wr`, `dmem_width[1:0]`, `dmem_sign_ext`, `dmem_wdata` out; `dmem_rdata`, `dmem_ready` in; `dmem_hold` out | Sub-word alignment and sign extension are done in the D-cache; `dmem_hold` says MEM is held for another reason, so an uncached access is not repeated |
| Interrupts | `ext_irq`, `timer_irq` in | Level-sensitive, to `mip.MEIP` (bit 11) and `mip.MTIP` (bit 7) |
| Cache control | `icache_invalidate` out | One pulse per FENCE.I |
| Counters | `perf_cnt[479:0]` out | As above |
| Retire trace | `retire_valid`, `retire_pc`, `retire_insn`, `retire_rd_we/addr/wdata`, `retire_mem_we/addr/wdata/width` out | One record per retired instruction, in program order; used by the lockstep benches, not by the SoC |
| RVFI | `rvfi_*` | Only with `` `define RISCV_FORMAL ``, for riscv-formal |

### Parameters and build options

| Name | Where | Default | Effect |
|---|---|---|---|
| `MEM_DEPTH` | `brv32p_soc`, `nexys_a7_top` | 8192 words (32 KB); 32768 (128 KB) on the board | SRAM size; the address bits above it are ignored (the SRAM aliases) |
| `INIT_FILE` | `brv32p_soc` | `firmware.hex` | SRAM contents at configuration (`$readmemh`); the rest is filled with NOP |
| `RESET_PC` | `brv32p_soc`, `brv32p_core` | `0x0000_0000` (`0x8000_0000` for the secure-boot build) | First fetch address |
| `IC_SETS`, `DC_SETS` | `brv32p_soc`; macros `IC_SETS_DEFAULT`, `DC_SETS_DEFAULT` (`rtl/pkg/brv32p_cache.vh`) | 256 (`IC_SETS`), 64 (`DC_SETS`) | Sets per cache (2 ways × 16-byte lines: 256 sets = 8 KB for the I-cache, 64 sets = 2 KB for the D-cache). Ways and line size are fixed by the RTL |
| `UART_CLK_DIV` | `brv32p_soc` | 867 (433 on the board: 115200 baud at 50 MHz) | Reset value of the UART bit period − 1; software can change it |
| `FUSE_HASH` | `brv32p_soc` | 0 | Secure-boot reference SHA-256 digest (the stand-in for one-time-programmable fuses) |
| `SECBOOT_GATE` | `brv32p_soc` | 0 | 1: instruction fetches outside `[ROM_BASE, ROM_LIMIT)` wait for BOOTED |
| `ROM_BASE`, `ROM_LIMIT` | `brv32p_soc` | `0x8000_0000`, `0x8000_4000` | The boot ROM's window |
| `BP_KIND` | `brv32p_core`; macro `BP_KIND_DEFAULT` (`rtl/pkg/brv32p_bp.vh`) | 2 | Branch predictor: 0 static not-taken, 1 one-bit, 2 two-bit counters, 3 gshare, 4 tournament |
| `BP_BHT_ENTRIES` | macro `BP_BHT_DEFAULT` | 256 | Direction-table entries |
| `BP_GH_BITS` | macro `BP_GH_DEFAULT` | 8 | Global history length (kinds 3 and 4) |
| `BTB_ENTRIES` | `branch_predictor`; macro `BP_BTB_DEFAULT` | 64 | BTB entries (direct mapped), shared by taken branches and jumps |
| `RAS_DEPTH` | `branch_predictor` (`BP_RAS_DEPTH` in `brv32p_core`); macro `BP_RAS_DEFAULT` | 4 | Return-address stack entries, 0 (none) or a power of two |
| `JALR_BTB` | `branch_predictor` (`BP_JALR_BTB` in `brv32p_core`); macro `BP_JALR_BTB_DEFAULT` | 1 | 1: a JALR that is not a return is predicted to its last target from the BTB; 0: not predicted |
| `` BRV32P_ENTROPY_RO `` | define | not set | Use the ring-oscillator entropy source; without it the simulation noise model is used, which synthesises to a stuck source that the health tests reject (fail-safe) |
| `` RISCV_FORMAL ``, `` RISCV_FORMAL_ALTOPS `` | define | not set | Add the RVFI port; replace the multiplier and divider by riscv-formal's stand-ins |
| `USE_MMCM`, `HARNESS_EN`, `DASH_EN`, `STFT`, `SOAK_BREAK_RESET` | `nexys_a7_top` | 1, 0, 1, 0, 0 | Board options: MMCM or simulation clock, test harness, dashboard, spectrogram, serial BREAK reset |

## Clocks and resets

### Clock domains

| Domain | Frequency | Source | Contents |
|---|---|---|---|
| `clk` (core) | 50 MHz on the board, fixed (REQ-FPGA-2) | `board_clk`: MMCM, VCO 1000 MHz, CLKOUT0 ÷ 20, from the 100 MHz oscillator | The whole SoC, the harness, `dash_core`, the spectrogram blocks |
| `pclk` (pixel) | 74.25 MHz | `pix_clk`: a second MMCM (VCO 742.5 MHz ÷ 10) | `vga_dash` and the spectrogram's video output only (1280 × 720 at 60 Hz) |
| Ring oscillators | free running | `zkr_ro_source` (only with `BRV32P_ENTROPY_RO`) | Eight combinational loops of 3 to 17 inverters, sampled into `clk` |

The SoC has no clock crossing inside it. Two crossings exist at the board level, each done one way only:

- **Counters to the dashboard.** `dash_core` freezes a set of numbers for 2²² core cycles and toggles `upd`; `vga_dash`
  passes the toggle through a three-flip-flop synchroniser (`ASYNC_REG`) and copies the frozen values. No handshake
  is needed because the values cannot change for the next 2²² cycles.
- **Ring oscillators to the sampler.** Two flip-flops sample the XOR of the rings; the paths into them are
  asynchronous by design and are constrained as false paths with the loops kept (`ALLOW_COMBINATORIAL_LOOPS`).

Every asynchronous input (switches, buttons, UART RX, the harness' RX and TX sense) passes two flip-flops before use.

### Reset

`rst_n` is active low and asynchronous: every flip-flop that has a reset is written in an
`always @(posedge clk or negedge rst_n)` process. On the board, `board_clk` holds reset until the MMCM has locked and
then releases it on a clock edge through a two-flip-flop synchroniser, so the SoC leaves reset in step with its clock.
The SoC reset is `rst_n & ~brk & ~soc_hold`: the harness' soft reset and hold and the optional serial BREAK reset join
the button reset; the harness itself is reset only by the board reset.

Memories are deliberately **not** reset, because a memory written inside an asynchronous-reset process is built
from flip-flops: the SRAM, the cache tag and data arrays and the gshare bookkeeping table have no reset. Their valid
bits (cache valid, LRU) are flip-flops and are reset. The register file, the BTB and the BHT are reset, entry by
entry, and so are built from flip-flops (section 11 gives the cost).

Pipeline flushes are synchronous and load the same values as reset: a flushed pipeline register is a NOP
(`0x0000_0013`) with `valid` clear and all control bits zero.

### Reset values that matter

| State | Reset value | Consequence |
|---|---|---|
| `pc_if` | `RESET_PC` | First fetch; the I-cache address is forced to `RESET_PC` while in reset |
| `mstatus` | 0 (MIE = 0) | Interrupts are disabled until software sets MIE |
| `mtvec` | 0 | A trap before software sets `mtvec` goes to address 0 |
| `mie`, `mepc`, `mcause`, `mtval`, `mscratch` | 0 | |
| `mcycle`, `minstret`, `mhpmcounter3`–`16` | 0 | `mcycle` counts from the first clock after reset |
| `mhpmevent`N | N − 2 | Counter N counts event N − 2 with no set-up |
| `mcountinhibit` | 0 | All counters run |
| BHT counters | `01` (weakly not taken) | |
| BTB entries, cache valid bits, LRU bits | invalid / 0 | Cold caches and predictor after reset |
| Return-address stack (speculative and committed copies) | pointers 0, entries 0 | A return before any call predicts address 0 and is corrected in EX |
| Register file | all 0 | |
| `acc`; `ar0`–`ar3` (address and stride); `lc`, `lp_start` | 0 | |
| `poly` (GF unit) | `0x1D` | The Reed–Solomon field x⁸ + x⁴ + x³ + x² + 1 |
| `q`, `q′`, `ζ`, `ζq′` (mod-q unit) | 3329, 3327, 0, 0 | ML-KEM's modulus, ready to use |
| Reservation (LR/SC) | invalid | |
| Zkr state | BIST | The first 1024 raw samples are health-tested before any ES16 value |
| UART bit period | `UART_CLK_DIV` | |
| Timer compare | `0xFFFF_FFFF` | No match until software sets it |
| GPIO direction | 0 (all inputs) | `gpio_out` is 0 until software sets the direction |
| Fuse block | `HASH_INIT`, unlocked; locks on the first clock after reset; STATUS 0 | No write to the reference survives a reset |

## The pipeline

### Stage overview

![The pipeline: the two fetch stages IF1 and IF2, decode, execute, memory and write-back, with the pipeline registers, the two forwarding paths into the EX operand multiplexers, the register-file write-back, the redirect paths to the next-PC multiplexer, and the hazard unit's stall and bubble controls. Structure from rtl/core/brv32p_core.v and rtl/core/hazard_unit.v.](fig/ds_pipeline.svg)

The core is a single-issue, in-order pipeline. One instruction can retire per cycle; every cycle in which none
retires is charged to exactly one cause by `perf_events.v` (section 6.5).

| Stage | Registers it loads | What happens |
|---|---|---|
| IF1 | the I-cache's address register and block-RAM output | The next fetch address is computed from the values `pc_if` and `straddle` will have in the next cycle, and the I-cache reads its tag and data block RAMs with it. A redirect is not on this path: it loads `pc_if`, and the target's word is requested in the following cycle (`fetch_wait`). |
| IF2 | IF/ID (`pc_id`, `instr_id`, `pc_inc_id`, prediction, `valid_id`, raw encoding) | The I-cache compares tags and selects the way. The core picks the 16-bit half at `pc[1]`, joins the halves of a straddling instruction, expands an RVC instruction to 32 bits (`compressed_decoder`), and looks up the BTB and BHT with `pc_if`. A predicted-taken branch sends fetch to the BTB target. |
| ID | ID/EX (operands, immediate, control bundle, register numbers, prediction) | `decoder` produces the 44-bit control bundle; the register file is read (a write in WB in the same cycle is bypassed into the read); the hazard unit checks the instruction against the one in EX. |
| EX | EX/MEM (`ex_result_mem`, `rs1_data_mem`, `rs2_data_mem`, control, `misaligned_mem`) | The forwarding multiplexers select each operand. The ALU, the Zk unit, the GF unit, the accumulator read path, the AGU and the loop unit compute; the divider runs; branches, jumps and loop ends resolve and a mispredict redirects fetch; the misaligned check is made; MRET and FENCE.I act. State updates of the extension units (acc, address registers, loop, `poly`, `q`, `ζ`) are committed at the EX-to-MEM edge. |
| MEM | MEM/WB (`mem_result_wb`, `csr_rdata_wb`, retire record) | The D-cache is accessed; the 33 × 33 multiplier forms MUL/MULH*; the mod-q unit reduces; the MAC products are formed; AMOs do their read and write; CSRs are read and written; exceptions and interrupts are taken. |
| WB | the register file | The result (memory/ALU path or CSR read) is written; the retire record is presented. |

### Forwarding

Operands are forwarded only into EX, from two places, selected by `hazard_unit.v` on the register numbers of the
instruction in EX:

| Select | Source | Condition | Priority |
|---|---|---|---|
| `FWD_EX_MEM` | `ex_result_mem`, the EX result registered at the end of EX | The instruction in MEM writes `rd` ≠ x0 equal to the source register | First |
| `FWD_MEM_WB` | `wb_rd_data`, the value being written back | The instruction in WB writes `rd` ≠ x0 equal to the source register | Second |
| `FWD_NONE` | The value read in ID (`rs1_data_ex`, `rs2_data_ex`) | Otherwise | |

A producer three instructions older is covered by the register file's write-through read: a read in ID sees a write
in WB in the same cycle.

Three kinds of result are **not** available in `ex_result_mem`, because they are formed in MEM: loads (including the
A instructions and the AGU loads), multiplies (MUL/MULH*, and the mod-q results that write `rd`), and CSR reads. Each
of these makes a dependent instruction wait one cycle (the hazards below) and then reach it from WB. Keeping these
values off the MEM-to-EX path is deliberate: forwarding a multiplier output or the CSR read multiplexer into EX was
in turn the critical path of the design ([RM], "FPGA results").

### Hazards, stalls and flushes

`hazard_unit.v` decides the stalls and flushes from the conditions below; the memory-side holds (`mem_stall`) are
formed in the core and freeze every stage. A held register keeps its value; a flushed register becomes a bubble.

| Cause and signal | Detected when | Action | Cost | Event (table in 6.5) |
|---|---|---|---|---|
| Divide in progress<br>`muldiv_busy` | A DIV/DIVU/REM/REMU is in EX and not finished | Hold IF, ID and EX (`stall_if`, `stall_id`, `stall_ex`); EX/MEM receives copies marked invalid | 33 cycles per divide (32 restoring steps and a done cycle) | 4 |
| Load-use<br>`load_use_hazard` | A load (`CTRL_MEM_RD`: LB…LW, LR.W, AMO*, `lh.a`/`lw.a`/`lhu.a`) is in EX, `rd` ≠ x0, and the instruction in ID reads `rd` | Hold IF and ID, bubble into EX (`flush_ex`) | 1 bubble | 1 |
| Mul-use<br>`mul_use_hazard` | A MUL/MULH/MULHSU/MULHU, or a mod-q instruction that writes `rd`, is in EX, and ID reads its `rd` | As load-use | 1 bubble | 2 |
| Accumulator use<br>`acc_use` (in<br>`mul_use_hazard`) | An `acc.rd`, `acc.rdh`, `acc.rdl` or `acc.rdx` is in ID while an accumulator update (custom-0 funct3 000) is in EX, or in MEM (`acc_wait`) | As load-use, repeated while the condition holds | 2 bubbles directly behind the update, 1 with one instruction between, none with two | 2 |
| CSR use<br>`csr_use_hazard` | A CSR instruction that writes `rd` is in EX, and ID reads `rd` | As load-use | 1 bubble | 3 |
| Mispredict<br>`branch_mispredict_ex` | In EX: direction wrong, or taken to a target other than the one fetch followed, or a taken prediction for an instruction that is not a branch, jump or loop end | Flush IF/ID and ID/EX; overrides any stall; `pc_if` loads the correct address; one `fetch_wait` cycle follows | 3 bubbles | 5 |
| MRET, FENCE.I<br>`mret_ex`, `fencei_take` | In EX | As a mispredict (FENCE.I also invalidates the I-cache) | 3 bubbles | 6 |
| Trap<br>`trap_enter` | An exception in MEM, or an interrupt taken at EX | As a mispredict, and also flush EX/MEM (`flush_mem`) so the instruction in EX cannot reach MEM | 3 bubbles plus the trapping instruction | 6 |
| D-cache wait<br>`dmem_stall` | A load or store in MEM and the D-cache not ready (miss, write buffer full, uncached access) | Hold every stage (`mem_stall`); MEM/WB carries no retirement | Miss: mean 13.0 cycles, measured [CS] | 8 |
| I-cache wait<br>`imem_stall` | The I-cache is filling a line | Hold every stage | Clean miss: 13 cycles, measured [CPI] | 7 |
| Mod-q second cycle<br>`mq_stall` | `mqmul2` or `gsmul2` in its first MEM cycle | Hold every stage for one cycle | 1 cycle | 4 |
| AMO read phase<br>`amo_stall` | An AMO read-modify-write in its read phase | Hold every stage until the read completes | 1 cycle or more | 4 (shared with the mod-q cycle) |
| Straddle<br>`fetch_valid` low | A 32-bit instruction starts in the upper half of a word that the fetch did not already hold | A bubble into ID while the second word is fetched | 1 bubble | 9 |

Rules that make the table hold under every combination, all from `hazard_unit.v` and `brv32p_core.v`:

- **Priority.** A busy divider takes precedence over the data hazards. A redirect overrides the stalls (flushing the
  instructions that were being held). A trap adds `flush_mem` to the redirect.
- **Redirects act only on a cycle when the pipeline advances.** During `mem_stall` the instructions in EX and MEM are
  held, so a redirect taken early would flush the branch itself while its new PC was lost. The mispredict, MRET,
  FENCE.I and trap conditions all include `!mem_stall`.
- **A mispredict waits while the divider holds a non-branch instruction in EX** that was predicted taken (a BTB alias):
  flushing then would remove the divide. The board soak found this case ([VP]; `doc/board_soak.md`).
- **A load-use bubble does not fire during a memory stall**: `flush_ex` acts only when `!mem_stall`.
- **The I-cache address ignores a mispredict** (`stall_if_raw`): the fetch made in the redirect cycle is discarded by
  `fetch_wait`, which keeps the branch compare off the block-RAM address path.

The rules for each pipeline register (when it is cleared, loaded or held) are tabulated in [PT], where the trace
checker enforces them on every cycle of every ISA and directed test.

### Instruction fetch and RVC alignment

Memory returns aligned 32-bit words; instructions are 16 or 32 bits long on any 16-bit boundary. In IF2 the core:

1. takes the half at `pc[1]`;
2. if `pc[1] = 0`, or the half is an RVC instruction, has a whole instruction;
3. otherwise has the first half of a straddling instruction: it keeps it in `half_buf`, sends a bubble to ID, fetches
   the next word and joins the halves the next cycle.

The bubble is avoided when the fetch already holds the half: when the next instruction in sequence starts in the
upper half of the word just read (after an RVC instruction in its lower half, or after a straddling instruction that
ended in it), the half is kept at once (`early_straddle`) and fetch goes straight on to the following word, or the
word after it (`word_plus2`). Both next-word sums come from registers, off the next-PC multiplexer.

A redirect loads `pc_if` with the target. The I-cache was read with the old address in that cycle, so the target's
word is requested in the next cycle (`fetch_wait`) and arrives the cycle after: this is the third bubble of every
redirect, the price of reading the I-cache's block RAM a cycle ahead (section 11.3).

### Branch prediction

| Item | Value |
|---|---|
| Direction predictor (default, `BP_KIND = 2`) | 256 two-bit saturating counters, indexed by `pc[8:1]` (halfword addresses, so two RVC instructions in one word do not share an entry); reset to weakly not-taken |
| Other kinds | 0 static not-taken, 1 one bit per entry, 3 gshare (counters indexed by `pc ⊕` 8 bits of resolved-branch history), 4 tournament (a chooser of two-bit counters picks kind 2 or kind 3 per branch) |
| BTB | 64 entries, direct mapped, indexed by `pc[6:1]`, tagged with `pc[31:7]`, holding a 32-bit target, a valid bit, and three bits for jumps: unconditional, push, pop |
| Lookup | In IF2, combinationally from `pc_if`. Fetch follows the BTB target when the BTB hits **and** the direction predictor says taken, or the entry is a jump; for a return (pop) the target is the top of the return-address stack |
| Update | In EX, once per conditional branch or loop-end instruction, on a cycle when the pipeline advances: the counter moves toward the outcome; the BTB entry is written only when the branch is taken. Jumps write their BTB entry as they leave EX for MEM, and do not train the counters or the history |
| Jumps | JAL always trains the BTB; JALR too unless it is a return (with a stack) or `JALR_BTB` is 0. A predicted jump costs no bubble; a mispredicted one the three-bubble redirect |
| Return-address stack | 4 entries, circular. Push and pop follow the hint table of the unprivileged specification (section 2.5), x1 and x5 the links: rd a link pushes; rs1 a link and rd not, or a different link, pops (with a push too: a coroutine swap); rd = rs1 = a link only pushes. A speculative copy changes in IF when a predicted call or return enters ID; a committed copy when a jump leaves EX (not if a trap flushes it); every redirect copies the committed stack, with that cycle's commit, into the speculative one |
| Loop ends | A hardware-loop end (`*.lp`, `lp.end`) is resolved like a branch (taken while `lc > 1`, to `lp_start`), so the predictor learns it and predicts it taken; the last pass is an ordinary mispredict |
| gshare history | Updated from outcomes resolved in EX, not speculatively; each prediction's history is remembered by fetch address in a 64-entry table, so a branch trains the counter it was predicted from |

Measured on the benchmark set (simulation, [BP]): the two-bit default mispredicts 14.5% of conditional branches,
gshare 4.5% and the tournament 3.8%; the whole-set CPI moves from 1.6701 to 1.6687 and 1.6670, because ML-KEM's
cycles dominate and are memory-bound. The default stays the two-bit table (section 12).

### Precise exceptions and trap entry and return

**Exceptions** are taken by the instruction in MEM, which does not retire:

| Cause | `mcause` | `mtval` | Detected |
|---|---|---|---|
| Illegal instruction (including reserved RVC encodings, unknown custom encodings, a read-only access to `seed`, WFI) | 2 | 0 | Decoded in ID, carried as `CTRL_ILLEGAL` |
| Breakpoint (EBREAK) | 3 | 0 | ID |
| Load address misaligned (loads, LR.W, AGU loads) | 4 | the address | EX (address known), taken in MEM |
| Store/AMO address misaligned (stores, SC.W, AMO*) | 6 | the address | EX, taken in MEM |
| Environment call from M-mode (ECALL) | 11 | 0 | ID |

If more than one applies, the priority is illegal, ECALL, EBREAK, misaligned. A misaligned access is suppressed (no
bus access and no change to an address register); it is not split in hardware.

**Why this is precise.** Every instruction older than the one in MEM has already passed MEM and completes. The
trapping instruction writes nothing: its CSR write is gated by `!trap_enter`, its memory access by the misaligned or
trap condition, its register write by `valid_wb` (cleared for an exception). Every younger instruction is removed: ID
and EX are flushed and `flush_mem` stops the instruction in EX from entering MEM. The extension units' state changes
only at the EX-to-MEM edge and only when `!flush_mem`, so a MAC, an address-register step, a loop count or an
`mq.cfg` behind a trapping instruction never takes effect. There are no instruction-fetch exceptions: there is no
memory protection, and with RVC a fetch address can never be misaligned (JALR clears bit 0).

**Trap entry** (one cycle, in `csr.v`): `mepc` ← the PC of the trapping instruction (`pc_mem` for an exception,
`pc_ex` for an interrupt); `mcause` and `mtval` as above; `mstatus.MPIE` ← `MIE`; `MIE` ← 0; fetch is redirected to
`mtvec` (direct mode only: bits [1:0] of `mtvec` are forced to 0). `mstatus.MPP` always reads `0b11`. A trap and MRET
also clear the LR/SC reservation.

**MRET** acts in EX: `MIE` ← `MPIE`, `MPIE` ← 1, fetch is redirected to `mepc`. Two ordering cases are handled in
hardware: an older `csrw mepc` still in MEM is forwarded to the return address, and an older `csrw mstatus` in MEM is
seen by the MRET's `MIE` update.

### Interrupts

| Source | Line | `mip` bit | `mcause` |
|---|---|---|---|
| External: GPIO (rising edge of an enabled pin) or UART (a received byte) | `ext_irq = gpio_irq \| uart_irq` | 11 (MEIP) | `0x8000_000B` |
| Timer (compare match) | `timer_irq` | 7 (MTIP) | `0x8000_0007` |

An interrupt is pending when `mstatus.MIE` is set and `mip & mie` is non-zero; external has priority over timer.
It is taken **at the instruction in EX**: that instruction and all younger ones are flushed, the instruction in MEM
completes normally, and `mepc` = `pc_ex`, so nothing runs twice after MRET. It waits while EX holds a bubble, while
the divider is busy, while MEM holds a CSR instruction (whose write the trap would otherwise override) or an
excepting instruction, and while the pipeline is held. Interrupt latency is therefore a few cycles plus any divide
or cache miss in progress. The lines are level-sensitive: software clears the source (GPIO status, UART read, timer
status) in the handler. There is no software interrupt (MSIP) and no interrupt controller; nesting is a software
matter (section 13).

## Functional units

Latency below is the number of cycles a dependent instruction must wait behind its producer, beyond the normal
one-per-cycle flow, with forwarding.

| Unit | Stage | Latency for a dependent instruction | Pipeline hold |
|---|---|---|---|
| ALU, Zk, GF, `sadd`/`ssub`/packed halves, `acc.rd*`, `ar.rd*`, `lp.rd*` | EX | 0 | none |
| Load (base, A, AGU) | MEM | 1 bubble | D-cache wait on a miss |
| MUL, MULH, MULHSU, MULHU | MEM | 1 bubble | none |
| DIV, DIVU, REM, REMU | EX | 0 after the result | 33 cycles |
| Mod-q (`mqadd2`, `mqsub2`, `ctadd2`, `ctsub2`, `mq.rd*`) | EX + MEM | 1 bubble | none |
| Mod-q (`mqmul2`, `gsmul2`) | EX + 2 × MEM | 1 bubble | 1 cycle |
| MAC update then `acc.rd*` | EX + MEM + 1 | 2 bubbles | none |
| CSR read | MEM | 1 bubble | none |
| AMO (read-modify-write) | MEM | 1 bubble | 1 cycle or more (read phase) |

### ALU

`alu.v`: the RV32I operations (ADD, SUB, SLL, SLT, SLTU, XOR, SRL, SRA, OR, AND, and pass-B for LUI and the CSR
immediate), on the forwarded operand A and operand B (forwarded `rs2` or the immediate). Combinational in EX. Branch
comparison is done beside it in `brv32p_core.v` on the forwarded operands; the branch target is `pc + imm`, the JALR
target is the ALU sum with bit 0 cleared. AUIPC and the link value `pc + 2/4` are formed in EX beside the ALU.

### M extension: multiply and divide

| Part | Design |
|---|---|
| Multiply | One 33 × 33 signed multiplier in **MEM** (`brv32p_core.v`), from operands registered at the end of EX; the operands are sign- or zero-extended per instruction, so one multiplier serves MUL, MULH, MULHSU and MULHU. Result in the same cycle. On the FPGA it maps to 4 DSP48 slices |
| Divide | `muldiv.v`: an iterative restoring divider in EX, 32 steps and a done cycle, on the magnitudes with the signs restored at the end; division by zero and overflow give the results the ISA defines. Operands are captured at the start, because forwarded values change while EX waits. A flush of EX abandons it (`kill`) |
| Interface | `start`, `hold`, `kill`, `op[2:0]`, `a`, `b` in; `result`, `busy`, `valid` out |
| Timing | The divide always takes 32 steps, whatever the data (it is not in Zkt's list, but has no early exit) |

**Decisions.** The multiply was moved from EX to MEM: in EX it sat behind the forwarding multiplexers and was the
critical path (58.8 → 64.3 MHz, and the DSP48 count fell from 15 to 7 because one 33 × 33 product replaced three
64-bit ones; [RM]). The divider's flush acts only on its control registers (`div_active`, `div_count`), which took the
branch-resolution path off about 140 operand-register enables (64.3 → 65.7 MHz; [RM]).

### A extension: LR/SC and AMOs

| Item | Design |
|---|---|
| Instructions | LR.W, SC.W, AMOSWAP/ADD/XOR/AND/OR/MIN/MAX/MINU/MAXU.W; `aq`/`rl` accepted and need no action (in-order, one port, stores in order) |
| Decode | Opcode `0101111`, funct3 010; given the control bits of a word load, so the load-use rule covers the result |
| Execution | In MEM, through the D-cache port. An AMO is phase 0 (read, kept in `amo_old`; MEM held by `amo_stall`) then phase 1 (write `f(amo_old, rs2)`). LR is the read alone; SC is the write alone, only if the reservation holds. `rd` receives `amo_old`, the loaded word, or `!sc_ok` |
| Reservation | One valid bit and address bits [31:2] (a one-word granule). Set when LR leaves MEM; cleared when SC leaves MEM (success or not), on a trap and on MRET. A plain store does not clear it |
| Atomicity | Holds because there is one hart and no other bus master: nothing else can use the D-cache port or the bus between the two phases, and interrupts are taken at EX after MEM completes. A second hart or a DMA engine would need an exclusive-access bus ([AX], section 3) |
| Misaligned | LR raises cause 4; SC and AMOs raise cause 6 |
| `misa` | `0x4000_1107` (MXL = 1, extensions A, B, C, I, M), read only |

### RVC expander

`compressed_decoder.v` is combinational and sits in IF2, between the alignment logic and the IF/ID register, so ID
only ever sees 32-bit instructions. It expands every standard RV32C encoding, maps the compressed register fields to
x8–x15, and flags reserved encodings (`illegal_c`); HINT encodings are not illegal. It also expands the eleven Zcb instructions (`c.lbu`, `c.lhu`, `c.lh`, `c.sb`, `c.sh`, `c.zext.b`, `c.sext.b`, `c.zext.h`, `c.sext.h`, `c.not`, `c.mul`), taken from encodings that were reserved; the rest of those spaces stays illegal ([ZB2]). An illegal compressed
instruction has its control bundle cleared to "illegal" in ID, so the expansion it produced cannot write anything.
`pc_inc` (2 or 4) comes from bits [1:0] of the fetched half and travels with the instruction for the link value and
the fall-through address.

### CSR file and counters

`csr.v` holds the Machine-mode CSRs (section 10) and the counters. CSR instructions read and write in **MEM**: the
read value is the old value, and the write is gated so it happens once (`!mem_stall`, `!trap_enter`). CSRRW writes,
CSRRS sets bits, CSRRC clears bits; the immediate forms take `zimm` through the ALU's pass-B path.

| Counter set | Design |
|---|---|
| `mcycle`, `minstret` | 64 bits, with high halves and the read-only user aliases `cycle`, `instret`, `cycleh`, `instreth`. Writable in M-mode (a write replaces that cycle's increment) |
| `mhpmcounter3`–`16` | 64 bits each; each counts the event its `mhpmevent` selects (0 counts nothing, 1–16 the events below); user aliases `hpmcounter3`–`16` |
| `mcountinhibit` | Bit 0 stops `mcycle`, bit 2 `minstret`, bit N counter N |
| Hardware read-out | `perf_cnt[479:0]` (`minstret` and counters 3–16, low halves) to the dashboard and the harness snapshot |

`perf_events.v` is a hardware copy of the cycle-attribution script `tests/bench/cpi_breakdown.py`. Each pipeline stage
carries a tag: an instruction, or a bubble with the reason it was made; the tags advance under the same rules as the
pipeline registers, and a cycle in which WB holds a bubble is charged to that bubble's reason. The ten cause events
therefore sum with `minstret` to `mcycle` exactly, which the checker `tests/bench/hpm_check.py` confirms cycle for
cycle at every marker [PC].

The event numbers, copied from [PC]:

@@table doc/performance_counters.md "Step 2: the event counters (Zihpm) and where the cycles go" 1@@

### Xbrvdsp: DSP unit, address generators and hardware loop

**Common rule.** Every Xbrvdsp unit with state commits a change only when its instruction moves from EX to MEM, is
valid and legal, and is not flushed (`!mem_stall && !stall_ex && !flush_mem`). A squashed instruction never changes
`acc`, an address register, the loop state, `poly`, `q` or `ζ`, and a younger instruction already in EX sees the new
value. No Xbrvdsp state has a CSR: each unit's state is read and restored with its own instructions, which keeps
every access in program order through the hazard rules above.

#### Multiply-accumulate unit (`dsp_unit.v`)

| Item | Design |
|---|---|
| State | `acc`, 40 bits signed: 8 guard bits over a 32-bit sum, so 256 full-scale Q15 products add without overflow; wraps at 40 bits |
| Function | `mac`, `dmac`, `msu`, `acc.set`, `acc.seth` update acc; `acc.rd` and `acc.rdh` round (half up), shift and saturate to 32 or 16 bits; `acc.rdl` and `acc.rdx` read all 40 bits exactly; `sadd`, `ssub`, `radd16`, `rsub16`, `pk16` use no state |
| Interface | EX: `update`, `funct7`, `funct3`, `a`, `b`, `sh`; MEM: `hold`, `a_mem`, `b_mem`; out: `result`, `acc_wait` |
| Timing | A MAC is committed at the EX-to-MEM edge; its two 16 × 16 products are formed in MEM from the registered operands; `acc` changes in the cycle after. Back-to-back MACs accumulate one per cycle. An `acc.rd*` waits while an update is in EX or MEM: 2 bubbles directly behind a MAC, 1 with one instruction between. The read path and the stateless operations are one cycle in EX |

#### Address generators (`agu.v`)

| Item | Design |
|---|---|
| State | `ar0`–`ar3`: a 32-bit address, a signed 16-bit stride in bytes, and a bit-reversed mode bit each |
| Function | `lh.a`, `lw.a`, `lhu.a` load from an address register and step it, linearly or by reverse-carry addition (the bit-reversed order of an FFT's input); `ar.set`, `ar.cfg`, `ar.mode` write the registers; `ar.rd`, `ar.rds`, `ar.rdm` read them |
| Interface | `update`, `insn`, `a`; out: `addr` (the load address, which replaces the ALU sum on the way to MEM), `result` |
| Timing | A load reads its register in EX, after every older update, so back-to-back loads on one register need no forwarding. Otherwise it is an ordinary load: the load-use rule, the D-cache, the misaligned check (which leaves the register unchanged, so the load runs again after the handler) |

#### Hardware loop (`loop_unit.v`)

| Item | Design |
|---|---|
| State | `lc` (the count) and `lp_start` (where the body begins) |
| Function | `lp.setup` sets the count and `lp_start` = pc + 4; the body's last instruction is marked (`mac.lp`, `dmac.lp`, `msu.lp` or `lp.end`): while `lc` > 1 it decrements `lc` and goes back to `lp_start`, otherwise `lc` becomes 0 and execution falls through; `lp.set`, `lp.sets`, `lp.rd`, `lp.rds` save and restore the loop |
| Interface | `update`, `valid`, `insn`, `pc`, `a`; out: `loop_end`, `loop_back`, `start`, `result` |
| Timing | The marked instruction resolves in EX as a branch and is predicted by the BTB and BHT, so a trained loop costs nothing per pass; the exit is a mispredict (3 bubbles) |

**Decisions.** The loop end is an instruction, not an address range: the reference model (Spike) cannot model a
fetch-side zero-overhead loop, and an instruction needs no `lp_end` comparator on the next-PC path, which is the
critical path ([DSP], step 4). Address registers were chosen over post-increment loads because the register file has
one write port ([DSP], step 2). The MAC was split over EX, MEM and the cycle after (2 Dec 2026) because, as a chip, the
16 × 16 multiply and 40-bit add behind the forwarding multiplexers was the slowest path; the cost is two bubbles for
an `acc.rd*` directly behind a MAC ([FM], step 1b).

### B and Zk scalar cryptography

`zk_unit.v` implements Zicond (`czero.eqz`, `czero.nez`: `rs1` masked to zero when `rs2` is zero or non-zero, [ZB2]) and the ratified B extension, Zba (`sh1add`, `sh2add`, `sh3add`), Zbb (`clz`, `ctz`, `cpop`, `max`, `maxu`,
`min`, `minu`, `sext.b`, `sext.h`, `zext.h`, `orc.b`, with `andn`, `orn`, `xnor`, `rol`, `ror`, `rori` and `rev8` shared with
Zbkb) and Zbs (`bclr`, `bclri`, `bext`, `bexti`, `binv`, `binvi`, `bset`, `bseti`), described in [BX], and the scalar
cryptography extensions. It implements Zbkb (`ror`, `rol`, `rori`, `andn`, `orn`, `xnor`, `pack`, `packh`, `brev8`, `rev8`, `zip`,
`unzip`), Zbkc (`clmul`, `clmulh`), Zbkx (`xperm4`, `xperm8`), Zknh (the SHA-256 and RV32 SHA-512 functions), Zkne and
Zknd (`aes32esi`, `aes32esmi`, `aes32dsi`, `aes32dsmi`).

| Item | Design |
|---|---|
| Encodings | The ratified ones, in the OP and OP-IMM opcodes (table in section 9.5); the decoder sets the extension write-back select |
| Interface | `insn` (the instruction in EX), `a`, `b` (forwarded operands); `result`. No state, no clock |
| Latency | One cycle in EX, combinational; a dependent instruction gets the result by forwarding |
| Structure | One barrel rotator shared by `ror`, `rori` and `rol`; for B, a 32-bit adder behind a three-way shift (`shNadd`), a signed and an unsigned comparator (`min`, `max`), a one-hot bit mask (Zbs), a leading-zero counter used by `clz` and, on the bit-reversed operand, `ctz`, and an adder tree for `cpop`; the full 63-bit carry-less product as an AND-XOR array for `clmul`/`clmulh`; a forward and an inverse S-box (256-entry case tables) with the GF(2⁸) MixColumns constant multiplies for AES; fixed wiring and XORs for SHA |
| Zkt | Every listed instruction takes one cycle whatever its operands: no early exit or data-dependent stall. Checked end to end: AES-128 with Zkne takes 5,018 cycles for two different keys and plaintexts (simulation, [ZK]) |

**Decision.** The standard encodings mean the compiler already emits the instructions and Spike already models them,
so the lockstep check needs no project model. Sharing one rotator saved about 400 LUTs over two ([RM]).

### GF unit

`gf_unit.v`: four independent byte lanes multiplied in GF(2⁸) modulo x⁸ + `poly`, where `poly` is an 8-bit register
(`gf.cfg` writes it, `gf.rd` reads it; reset `0x1D`, AES uses `0x1B`). Each lane forms the 15-bit carry-less product
and folds the top seven bits back with x⁸⁺ʲ mod P, j = 0…6; those seven constants depend only on `poly`, so they come
from the register and stay off the forwarding path. Combinational in EX, one cycle, no data-dependent timing. A
`gfmul4` straight after a `gf.cfg` already uses the new field. Interface: `update`, `funct7`, `a`, `b`; `result`.
Cost on the FPGA: 186 LUTs and 8 registers (tool estimate, [FF]).

### mq_unit: ML-KEM arithmetic mod q

![The mod-q unit across EX and MEM: operand isolation and the products and Montgomery quotients in EX, the EX/MEM registers (products p, quotients m, operands a and b), the extra MEM cycle of mqmul2 and gsmul2, the multiply-add s = p + m·q, the parallel finish (mq_finish) and the result select. Structure from rtl/core/mq_unit.v and rtl/core/mq_finish.v.](fig/ds_mq.svg)

**Function.** Two independent 16-bit lanes of arithmetic modulo an odd q held in state, with Montgomery
multiplication, R = 2¹⁶: mont(p) = (p + ((p · q′) mod R) · q) / R, reduced once, which equals p · R⁻¹ mod q when
q′ = −q⁻¹ mod R. With q = 3329 and q′ = 3327 (the reset values) it serves ML-KEM [FIPS203]; any odd q below 2¹⁵ works
(the directed test also uses Falcon's 12289). `ctadd2`/`ctsub2` are the two halves of a Cooley–Tukey butterfly
(a ± ζb), and `mqadd2` with `gsmul2` a Gentleman–Sande butterfly (a + b, ζ(b − a)), so two instructions do two
butterflies. Encodings in section 9.3.

**Interface.** EX side: `update` (apply `mq.cfg`/`mq.zeta`), `load` (an mq instruction is moving to MEM), `funct7_ex`,
`a_ex`, `b_ex`. MEM side: `in_mem`, `hold`, `funct7_mem`, `a_mem`, `b_mem`; outputs `result_mem` and `stall`.

**Datapath and timing.**

| Instruction | EX | First MEM cycle | Final MEM cycle |
|---|---|---|---|
| `ctadd2`, `ctsub2` | p = ζ · b and m = ζq′ · b mod R, in parallel (ζq′ is precomputed by `mq.zeta`) | (none) | s = p + m · q; t = s >> 16; `mq_finish` |
| `mqmul2` | p = a · b | m = p[15:0] · q′ mod R; holds the pipeline | as above |
| `gsmul2` | d = b − a mod q | p = ζ · d, m = ζq′ · d mod R; holds the pipeline | as above |
| `mqadd2`, `mqsub2` | (operands registered) | (none) | addq, subq |
| `mq.cfg`, `mq.zeta` | state written at the EX-to-MEM edge (`mq.cfg` also clears ζ and ζq′) | (none) | (none) |
| `mq.rd`, `mq.rdz` | (none) | (none) | the state |

**Key decisions.**

- *At most one multiplier in series per stage, and none behind an adder in EX.* The first version did the whole
  reduction in MEM (two multipliers and three add-and-compare stages in series) and the FPGA clock fell from 65.3 to
  47.5 MHz; precomputing ζq′ moved one multiplier into EX in parallel with the product ([LC]).
- *The finish forms every candidate at once.* Each result is a sum of a, t and 0, 1 or 2 times q; `mq_finish` forms
  them all and picks one with two selects instead of reducing and then adding in series. A formal proof
  (`tests/formal/sva/mq_finish.sby`) shows it equal to the series form for all 2⁴⁹ inputs of a lane ([FM]).
- *q in state, not fixed*, as `poly` is for the GF unit; *Montgomery, not Barrett*, because the reference ML-KEM code
  keeps its twiddle factors in Montgomery form, so results compare directly with it.
- *Operand isolation.* The unit's inputs are forced to zero unless an mq instruction is in EX, so code that does not
  use it does not toggle its multipliers ([LC], step 5b).
- *A dependent instruction waits one cycle*, as behind a multiply (the mul-use rule; `mq_wr_ex` feeds `ex_mul`).

**Cost.** On the FPGA: 1,291 LUTs, 97 registers and 9 DSP48 slices (tool estimate, [LC], before the 2 Dec 2026
change). As a chip, the MEM stage of this unit is still the worst routed path on both kits ([FM]; section 11.3).

### Zkr entropy source and health tests

| Item | Design |
|---|---|
| CSR | `seed` at `0x015`. Bits [31:30] OPST, [15:0] entropy in ES16, other bits 0. Reading ES16 consumes it. A read-only access (CSRRS/CSRRC with rs1 = x0, CSRRSI/CSRRCI with zero immediate) is an illegal instruction; the written value is ignored |
| Source | `zkr_ro_source.v` with `BRV32P_ENTROPY_RO`: 8 free-running rings of 3, 5, …, 17 inverters, XORed, sampled through two flip-flops every 64 clocks. Without the define, `zkr_noise_model.v`: a deterministic biased coin for simulation only, stuck at 1 in synthesis so that the health test fails and `seed` reads DEAD |
| Fold | Each output bit is the XOR of 4 raw samples (`FOLD`); not a conditioner. Software must hash several ES16 values before use |
| Health tests (`zkr_health.v`) | Repetition count: 41 identical samples fail. Adaptive proportion: 793 or more of a 1024-sample window equal to its first sample fail. Cutoffs for a false-alarm rate of 2⁻²⁰ and an **assumed** min-entropy of 0.5 bit per raw sample [SP90B] |
| States | BIST (the first 1024 samples tested) → WAIT/ES16; any failure → DEAD, held until reset |
| Interface | `seed_rd` (a completed read) in; `seed_val`, `health_fail`, `bist_done_o` out |

The OPST states, copied from [ES]:

@@table doc/entropy_source.md "What Zkr guarantees, and what it leaves to software" 1@@

**Status.** The ring-oscillator source has not been measured on the board; the 0.5-bit assumption stands until the
SP 800-90B estimators are run on its raw bits (REQ-SEC-5, Partly met). Next: capture raw bits on the board and replace
the assumed min-entropy with the measured one.

## Memory system

![Cache organisation: the address split shared by both caches, the I-cache's block-RAM arrays read a cycle ahead with the tag compare in IF2, and the D-cache's LUT-RAM ways, uncached bypass, write-through policy and one-entry write buffer. Structure from rtl/cache/icache.v and rtl/cache/dcache.v; the miss penalties are simulation measurements from doc/cache_sweeps.md.](fig/ds_cache.svg)

### I-cache

| Item | Value |
|---|---|
| Size and shape | 8 KB: 256 sets × 2 ways × 16-byte lines (4 words), the default since 2 Dec 2026; `SETS` is a parameter, ways and line size are fixed |
| Address split | tag [31:12] (20 bits), set [11:4], word [3:2] |
| Storage | Tags and data in four block-RAM arrays (`tag0`, `tag1`, `data0`, `data1`), each with one registered read port; valid and LRU bits in flip-flops |
| Lookup | Two-stage: the core presents `addr_next` (the word wanted next cycle) in IF1; the arrays are read with it; in IF2 only the tag compare and way select are left. A hit is one cycle |
| Miss | `S_IDLE` → `S_FILL` (4 single-word reads on AXI master 0) → `S_DONE` (delivers the word the fetch asked for from `crit_word`, while the arrays are read for the next fetch) → `S_IDLE`. Clean miss: 13 cycles (simulation, [CPI]) |
| Replacement | One LRU bit per set (true LRU for 2 ways) |
| FENCE.I | `invalidate` clears every valid bit, also in the cycle a fill completes |
| Coherence | None in hardware with the D-cache; FENCE.I makes stores visible to fetch (the D-cache is write-through, so memory is already current) |

### D-cache

| Item | Value |
|---|---|
| Size and shape | 2 KB: 64 sets × 2 ways × 16-byte lines, same address split |
| Storage | Tags and data in LUT RAM (one 1-D array each, written through a single port so the tools infer RAM); valid and LRU in flip-flops |
| Lookup | Combinational in MEM: a hit returns data in the same cycle (no stall) |
| Policy | Write-through, write-allocate: a store hit writes the line and enters the write buffer; a store miss fills the line and then writes it |
| Write buffer | One entry (address, data, byte strobes). A store hit proceeds when the buffer is free; the buffer drains on AXI master 1 in the background. Fills and uncached reads wait for it, so loads and stores stay in order |
| Uncached window | `addr[31:28] = 2`: a load is one bus read (`DC_UNC_RD`); a store goes straight to the write buffer; nothing is allocated. `DC_UNC_DONE` holds the result while the core holds MEM (`hold`), so a held instruction never reads or writes a register twice (a second read of the UART data register would lose a byte) |
| States | `DC_IDLE`, `DC_FILL`, `DC_FILL_DONE`, `DC_WRITE_THROUGH`, `DC_UNC_RD`, `DC_UNC_DONE` |
| Sub-word | Byte and halfword loads are aligned and sign- or zero-extended in the cache; stores produce byte strobes |
| Miss penalty | Mean 13.0 cycles (data side) over the benchmarks, including write-buffer waits (simulation, [CS]) |
| FENCE | A no-op: with one hart, in-order issue and an in-order write buffer, memory operations are already ordered |

### AXI4-Lite fabric

| Item | Design |
|---|---|
| Masters | M0: I-cache (read only). M1: D-cache (read and write) |
| Slaves | S0: SRAM (`addr[31:28]` ≠ 2). S1: peripheral bridge (`addr[31:28]` = 2) |
| Arbitration | One transaction at a time, chosen in the idle state by fixed priority: M1 write, then M1 read, then M0 read |
| Transactions | Single beat (no bursts, no IDs, no outstanding transactions); AW and W are presented together; each address and data beat is offered once (VALID drops after the slave accepts it, as AXI requires) |
| Write completion | `m1_wr_done` pulses on the slave's B response; it clears the D-cache's write buffer |
| SRAM (`axi_sram.v`) | `MEM_DEPTH` 32-bit words in block RAM, one registered read port and one byte-enabled write port; indexed by `addr[AW+1:2]`, so the SRAM aliases across the whole non-peripheral space; initialised from `INIT_FILE` |
| Bridge (`axi_periph_bridge.v`) | Read and write state machines; decodes the slot from `addr[11:8]` and passes `addr[7:0]`, a one-cycle read or write strobe and the data to the selected peripheral; read data is registered from the peripheral's combinational output |

**Decision.** The D-cache's priority over the I-cache lets a store drain or a load miss proceed ahead of a fetch;
a fetch miss behind it waits. With one transaction at a time the fabric is simple to prove (REQ-MEM-1's VALID/READY
properties are checked for all depths, [VP]), at the cost of no overlap between instruction and data traffic.

### Memory map

![The memory map: SRAM everywhere outside the peripheral window, which is decoded on bits [11:8] into nine 256-byte slots. Not to scale. From rtl/bus/axi_interconnect.v, axi_periph_bridge.v and axi_sram.v.](fig/ds_memmap.svg)

| Address | Size | Target | Cached | Notes |
|---|---|---|---|---|
| `0x0000_0000`–`0x1FFF_FFFF` | 512 MB window | SRAM (S0) | yes | `MEM_DEPTH` words, aliased; the program starts at `RESET_PC` = 0 |
| `0x2000_0000`–`0x2000_00FF` | 256 B | GPIO (slot 0) | no | |
| `0x2000_0100`–`0x2000_01FF` | 256 B | UART (slot 1) | no | |
| `0x2000_0200`–`0x2000_02FF` | 256 B | Timer (slot 2) | no | |
| `0x2000_0300`–`0x2000_03FF` | 256 B | Secure-boot fuse block (slot 3) | no | |
| `0x2000_0400`–`0x2000_04FF` | 256 B | Dashboard text (slot 4), port `dash_*` | no | Write only; reads return 0 |
| `0x2000_0500`–`0x2000_07FF` | 3 × 256 B | Extension slots 5–7, port `x_*` | no | The spectrogram's blocks on the STFT build; reads 0 otherwise |
| `0x2000_0800`–`0x2000_08FF` | 256 B | Test harness (slot 8), port `h_*` | no | Reads 0 without the harness |
| `0x2000_0900`–`0x2000_0FFF` | | Alias of slot 0 (GPIO) | no | |
| `0x2000_1000`–`0x2FFF_FFFF` | | Aliases of the above (bits [27:12] ignored) | no | |
| `0x3000_0000`–`0xFFFF_FFFF` | | SRAM aliases (S0) | yes | The secure-boot build places its ROM image at `0x8000_0000` and the application at `0x8000_4000` |

On the board the boot "ROM" is SRAM initialised by the bitstream and reached through its alias at `0x8000_0000`; with
`SECBOOT_GATE` the I-cache cannot fetch outside `[0x8000_0000, 0x8000_4000)` until the fuse block reports BOOTED.

## Peripherals

Every peripheral register is 32 bits, word addressed by the offset in its slot. Reads have no side effects except
where stated.

### GPIO (`0x2000_0000`)

| Offset | Name | Access | Reset | Function |
|---|---|---|---|---|
| `0x00` | DATA_OUT | RW | 0 | Output values; `gpio_out = DATA_OUT & DIR` |
| `0x04` | DATA_IN | RO | 0 | Input pins after a two-flip-flop synchroniser |
| `0x08` | DIR | RW | 0 | 1 = output, per bit |
| `0x0C` | IRQ_EN | RW | 0 | Interrupt enable, per bit |
| `0x10` | IRQ_STATUS | RW1C | 0 | Set by a rising edge of an enabled input; write 1 to clear. `gpio_irq = |(IRQ_STATUS & IRQ_EN)` |

On the board: bits [15:0] in are the switches, [20:16] the debounced buttons; bits [15:0] out are the LEDs and
[31:16] the right-hand four 7-segment digits.

### UART (`0x2000_0100`)

| Offset | Name | Access | Reset | Function |
|---|---|---|---|---|
| `0x00` | TX_DATA | WO | | Write a byte to send (8N1). Ignored while TX is busy: poll STATUS first |
| `0x04` | RX_DATA | RO | 0 | The last received byte; **reading clears RX valid** |
| `0x08` | STATUS | RO | 0 | [0] TX busy, [1] RX valid, [2] RX overrun |
| `0x0C` | CLK_DIV | RW | `UART_CLK_DIV` | Bit period − 1, in clock cycles |

`uart_irq` = RX valid. RX samples at mid-bit after a two-flip-flop synchroniser; there is no FIFO.

### Timer (`0x2000_0200`)

| Offset | Name | Access | Reset | Function |
|---|---|---|---|---|
| `0x00` | CTRL | RW | 0 | [0] enable, [1] auto-reload |
| `0x04` | PRESCALER | RW | 0 | The count advances every PRESCALER + 1 cycles |
| `0x08` | COMPARE | RW | `0xFFFF_FFFF` | When COUNT ≥ COMPARE at a tick, STATUS is set and COUNT returns to 0 (auto-reload) or holds |
| `0x0C` | COUNT | RW | 0 | The counter |
| `0x10` | STATUS | RW1C | 0 | [0] match; write 1 to clear. `timer_irq` = match |

### Secure-boot fuse block and gate (`0x2000_0300`)

| Offset | Name | Access | Function |
|---|---|---|---|
| `0x00`–`0x1C` | HASH[0..7] | RO once locked | Reference SHA-256 digest (`FUSE_HASH`), word 0 first; the block locks on the first clock after reset |
| `0x20` | STATUS | RW, write-once | 0 running, 1 booted, 2 refused. A write of 1 is granted only if CAND = HASH (otherwise STATUS becomes 2); a write of 2 refuses; any write once STATUS is 1 or 2, or before the lock, is ignored |
| `0x24` | LOCK | RO | [0] locked |
| `0x40`–`0x5C` | CAND[0..7] | RW | The digest the boot ROM computed |

The comparison is made in hardware, so a boot-ROM bug cannot turn a mismatch into a match. `boot_status` drives the
board's RGB LEDs (2 lights red). `secboot_gate` (with `SECBOOT_GATE = 1`) drops the I-cache's memory requests outside
`[ROM_BASE, ROM_LIMIT)` until STATUS = 1, so a core that jumps early waits at the fetch: a safe halt. It relies on the
I-cache valid bits being reset, and does not restrict data accesses (the ROM must read the image to hash it). The
properties of the block and the gate are proved (`tests/formal/sva/secboot_props.sv`, [SB]).

### Test harness (`0x2000_0800`, board level)

`test_harness.v` is built only with `HARNESS_EN = 1`. It decodes 9-byte frames (sync `0x3C`, op, address, 4 data
bytes, CRC-16/CCITT-FALSE) from the UART RX pin in hardware, measures the bit time from the sync byte (115200 to
1 Mbaud), and can override the switches and buttons, reset or hold the SoC, and take an atomic snapshot of the LEDs,
inputs, boot status and the 15 counters, with the CPU hung or in reset. It cannot reach SRAM, the ROM, the fuse block
or the UART and GPIO registers, and it is not a debugger. The CPU reaches the same registers at `0x2000_0800`. Its
cost was measured at +1,421 LUTs and +1,351 flip-flops on the STFT build, within the 1,500 / 1,800 budget of
REQ-TH-14 (tool estimate, [TH]). The registers, copied from [TH]:

@@table doc/test_harness.md "Registers" 1@@

## Custom instruction set summary

### Encoding formats

![The R and I formats used by the custom instructions, and the allocation of the custom-0 and custom-1 opcodes by funct3, coloured by the unit that executes them. From rtl/core/decoder.v and the extension documents.](fig/ds_encoding.svg)

All Xbrvdsp instructions use the two custom major opcodes: custom-0 (`0001011`, R type) for the accumulator,
saturating and packed operations, the GF unit and the mod-q unit; custom-1 (`0101011`) for the address generators and
the hardware loop. Every encoding not listed below is an illegal instruction (cause 2): the decoder checks the
fields that must be zero. They are reached from C and assembly with `.insn` (no compiler change), and the Spike model
`tools/spike_xbrvdsp/xbrvdsp.cc` implements every one for the lockstep check.

### Accumulator, saturating and packed instructions (custom-0)

Multiply-accumulate and accumulator access, copied from [DSP], step 1:

@@table doc/dsp_extension.md "Step 1: the multiply-accumulate unit" 1@@

Saturating add and subtract, copied from [DSP], step 5a:

@@table doc/dsp_extension.md "Step 5a: saturating add and subtract" 1@@

Packed halves, copied from [DSP], step 5c:

@@table doc/dsp_extension.md "Step 5c: packed halves" 1@@

### GF(2⁸) and mod-q instructions (custom-0)

GF(2⁸), copied from [FF]:

@@table doc/finite_fields.md "Step 2: a packed GF(2⁸) multiply" 1@@

Mod q (all custom-0, funct3 110), copied from [LC]:

@@table doc/lattice_crypto.md "The instructions" 1@@

### Address generators and hardware loop (custom-1)

Address generators, copied from [DSP], step 2 (N is the register number, 0–3):

@@table doc/dsp_extension.md "Step 2: address generators" 1@@

Hardware loop, copied from [DSP], step 4:

@@table doc/dsp_extension.md "State and instructions" 1@@

### Standard extensions beside the custom ones

The B, Zicond, scalar-crypto and atomic instructions use the ratified encodings ([SCR], [ISA], [BX], [ZB2]); their fields as decoded in
`rtl/core/decoder.v`:

| Instructions | Opcode | funct3 | funct7 / imm[11:0] |
|---|---|---|---|
| `ror`, `rol` (Zbb and Zbkb) | OP | 101, 001 | 0110000 |
| `andn`, `orn`, `xnor` (Zbb and Zbkb) | OP | 111, 110, 100 | 0100000 |
| `pack`, `packh` (`zext.h` is `pack` with `rs2` = x0) | OP | 100, 111 | 0000100 |
| `clmul`, `clmulh` | OP | 001, 011 | 0000101 |
| `xperm4`, `xperm8` | OP | 010, 100 | 0010100 |
| `sha512sum0r`, `sha512sum1r`, `sha512sig0l`, `sha512sig1l`, `sha512sig0h`, `sha512sig1h` | OP | 000 | 0101000, 0101001, 0101010, 0101011, 0101110, 0101111 |
| `aes32esi`, `aes32esmi`, `aes32dsi`, `aes32dsmi` | OP | 000 | {bs, 10001}, {bs, 10011}, {bs, 10101}, {bs, 10111}; bs = byte select in [31:30] |
| `sh1add`, `sh2add`, `sh3add` (Zba) | OP | 010, 100, 110 | 0010000 |
| `min`, `minu`, `max`, `maxu` (Zbb) | OP | 100, 101, 110, 111 | 0000101 |
| `bclr`, `bext` (Zbs) | OP | 001, 101 | 0100100 |
| `binv`, `bset` (Zbs) | OP | 001 | 0110100, 0010100 |
| `rori` | OP-IMM | 101 | 0110000 (funct7), shamt in [24:20] |
| `bclri`, `bexti`, `binvi`, `bseti` (Zbs) | OP-IMM | 001, 101, 001, 001 | 0100100, 0100100, 0110100, 0010100 (funct7), shamt in [24:20] |
| `clz`, `ctz`, `cpop`, `sext.b`, `sext.h` (Zbb) | OP-IMM | 001 | `0x600`, `0x601`, `0x602`, `0x604`, `0x605` |
| `orc.b` (Zbb) | OP-IMM | 101 | `0x287` |
| `czero.eqz`, `czero.nez` (Zicond) | OP | 101, 111 | 0000111 |
| `brev8`, `rev8` (Zbb and Zbkb), `unzip` | OP-IMM | 101 | `0x687`, `0x698`, `0x08F` |
| `zip`, `sha256sum0`, `sha256sum1`, `sha256sig0`, `sha256sig1` | OP-IMM | 001 | `0x08F`, `0x100`, `0x101`, `0x102`, `0x103` |
| `lr.w`, `sc.w`, `amoswap.w`, `amoadd.w`, `amoxor.w`, `amoand.w`, `amoor.w`, `amomin.w`, `amomax.w`, `amominu.w`, `amomaxu.w` | AMO (`0101111`) | 010 | funct5 [31:27]: 00010 (rs2 = 0), 00011, 00001, 00000, 00100, 01100, 01000, 10000, 10100, 11000, 11100 |

OP is `0110011` and OP-IMM is `0010011`. No other instruction is added to the standard opcodes.

## CSR map

| Address | Name | Access | Reset | Notes |
|---|---|---|---|---|
| `0x015` | `seed` | RW (must write) | | Zkr entropy source; a read-only access traps (section 6.10) |
| `0x300` | `mstatus` | RW | 0 | Only MIE (bit 3) and MPIE (bit 7) are writable; MPP reads `0b11` |
| `0x301` | `misa` | RO | `0x4000_1107` | RV32, A, B, C, I, M; writes ignored |
| `0x304` | `mie` | RW | 0 | MEIE bit 11, MTIE bit 7 are the ones with sources |
| `0x305` | `mtvec` | RW | 0 | Direct mode only: bits [1:0] read 0 |
| `0x320` | `mcountinhibit` | RW | 0 | Bit 0 `mcycle`, bit 2 `minstret`, bit N `mhpmcounter`N |
| `0x323`–`0x330` | `mhpmevent3`–`16` | RW | N − 2 | Event number (5 bits) |
| `0x340` | `mscratch` | RW | 0 | |
| `0x341` | `mepc` | RW | 0 | Bit 0 reads 0 (IALIGN = 16) |
| `0x342` | `mcause` | RW | 0 | |
| `0x343` | `mtval` | RW | 0 | The address for a misaligned access; 0 otherwise |
| `0x344` | `mip` | RO | | MEIP bit 11, MTIP bit 7, from the lines; writes ignored |
| `0xB00`, `0xB80` | `mcycle`, `mcycleh` | RW | 0 | |
| `0xB02`, `0xB82` | `minstret`, `minstreth` | RW | 0 | |
| `0xB03`–`0xB10`, `0xB83`–`0xB90` | `mhpmcounter3`–`16`, high halves | RW | 0 | |
| `0xC00`, `0xC80` | `cycle`, `cycleh` | RO | | User aliases; writes ignored |
| `0xC02`, `0xC82` | `instret`, `instreth` | RO | | |
| `0xC03`–`0xC10`, `0xC83`–`0xC90` | `hpmcounter3`–`16`, high halves | RO | | |
| `0xF14` | `mhartid` | RO | 0 | |

Any other CSR address reads 0 and ignores writes; it does not trap (section 13). There is no custom CSR: the
I-cache is invalidated by FENCE.I, and the Xbrvdsp state is reached through its own instructions.

## Implementation notes

### FPGA

Target: Artix-7 xc7a100tcsg324-1 (Nexys A7-100T), Vivado 2025.2.

| Figure | Value | Kind | Source |
|---|---|---|---|
| Board clock (REQ-FPGA-2, Met) | **50 MHz**, fixed; every board build meets timing, setup slack +0.220 ns (soak build with the dashboard) to +1.685 ns (bring-up), one run per build | Tool estimate (slack); board (the runs) | [RS], [FM] |
| Timing margin (REQ-FPGA-5, at least +0.5 ns; Met) | Every board build has at least +0.5 ns (5 Dec 2026, main f6206cd, Vivado tool estimates, one run each): board top +1.238 ns, soak +1.397 ns, STFT +1.885 ns, STFT with the test harness +1.620 ns, dashboard with the test harness +1.937 ns, ML-KEM +1.238 ns (the board top's netlist with another program) and secure boot +0.907 ns. Before that, with the 8 KB I-cache and call and return prediction (3 Dec 2026): board top +0.910 ns, soak +0.695 ns (+0.613 and +0.654 ns before call and return prediction). Built with the 2 KB I-cache: bring-up +1.685 ns, STFT +1.160 and +0.928 ns, harness builds +0.503 to +0.572 ns; an earlier board top +0.349 ns and soak with the dashboard +0.220 ns | Tool estimate | [RS], [TH] |
| Fmax, whole SoC out of context (a characteristic, measured at a 10 ns constraint) | **65.6 MHz** (WNS −5.24 ns, 5 Dec 2026, after the read-only CSR fix: a tie inside the noise) and before it 66.1 MHz (WNS −5.13 ns, with Zcb and Zicond and the counters counted one cycle late, 4 Dec 2026; 66.0 MHz (WNS −5.16 ns) without Zcb and Zicond, 3 Dec 2026; 58.2 MHz with the B extension and 60.0 MHz (WNS −6.66 ns) with the 8 KB I-cache and call and return prediction; 57.2 MHz before call and return prediction and 58.7 MHz with the 2 KB I-cache, the same path, inside the ±1.5 MHz run-to-run noise) | Tool estimate | [RM], FPGA results; [FM], step 1b |
| LUTs / registers / DSP48 slices, same run | 15,753 (24.9%) / 10,989 (8.7%) / 17 | Tool estimate | [RM], FPGA results |
| Block RAM (36 Kb tiles) | 11: 8 for the 32 KB SRAM, 3 (two RAMB36 and two 18 Kb halves) for the 8 KB I-cache | Tool estimate | [RM], FPGA results |
| Power, vectorless, in the out-of-context run at its 10 ns constraint | 285 mW (200 mW dynamic, 85 mW static); default toggle rates, a comparison between designs, not a program's power | Tool estimate | [RM], FPGA results |
| Critical path, same run | 25 logic levels, 16.4 ns, 74% routing: the redirect and counter loop | Tool estimate | [RM], FPGA results |
| Soak build at a 10 ns constraint (a measurement, not committed) | WNS −7.404 ns: about 57 MHz achievable | Tool estimate | [FM] |
| Branch predictor tables; register file | 4,224 and 992 flip-flops (reset per entry, so not RAM) | Tool estimate | [FM], [BP] |

The OOC run and the board build are different builds and tool runs, so their clock figures are not directly
comparable; run-to-run placement noise is about ±1.5 MHz ([RM]). The 10 ns constraints are measurement set-ups that
expose the critical paths; the requirement is the 50 MHz board clock with margin, and performance is specified by
benchmarks per MHz (REQ-PERF-1 to 4 in [RS]).

### ASIC estimate

The core alone (`brv32p_core`, every extension, without the caches, bus and SRAM, which a chip would build as
macros), through OpenROAD-flow-scripts to a routed layout with no DRC or antenna violations. All are **tool
estimates** at one corner per kit, after the 2 Dec 2026 multiplier pipelining. The clock reached is reported as a
characteristic of each kit, as an IP datasheet states it; CoreMark and ML-KEM times at these clocks are
extrapolations (cycles measured in simulation with the 2 KB I-cache, the configuration put through the chip flow, the 8 KB default not having been; clock estimated; [RS], REQ-ASIC-2): about 224 CoreMark on sky130 and about
1,976 on ASAP7, and ML-KEM-512 Decaps in about 9.0 ms and about 1.02 ms.

| | sky130 (130 nm, TT 25 °C 1.80 V) | ASAP7 (7 nm predictive, FF corner) |
|---|---|---|
| Constraint (measurement set-up) | 10 ns | 1,000 ps |
| Worst slack, routed | −1.28 ns | −280 ps |
| Clock reached, routed | **88.7 MHz** | **781 MHz** |
| Standard-cell area | 0.711 mm² (about 190 kGE) | 0.0111 mm² (kGE not yet reported) |
| Worst family, routed | `mem_result_wb` (the mod-q finish) | `mem_result_wb` |
| Flip-flops | 8,373 | 8,373 |
| Energy per ML-KEM polynomial product, reference C | 99.4 µJ | 3.42 µJ |
| Energy per product, `mq_unit` kernels | 14.4 µJ (6.9× less) | 0.51 µJ (6.7× less) |
| CoreMark at that clock (extrapolation: 2.53 per MHz, simulation, 2 KB I-cache build) | about 224 | about 1,976 |
| ML-KEM-512 Decaps at that clock (extrapolation: 800,126 cycles, simulation, 2 KB I-cache build) | about 9.0 ms | about 1.02 ms |
| REQ-ASIC-2 (clock, area and benchmarks per kit) | Partly met: clock, area and extrapolated benchmarks reported | Partly met: as sky130, area in mm² only |

The energy per product comes from switching activity recorded in simulation (98.3% of the flip-flops annotated in the
first build) and the cycles per product of that simulation: 95,337 for the reference C and 15,902 for the kernels
([ASIC]). The per-module area on sky130, synthesised on the first build (before the multiplier pipelining, which added
1.2% of area), puts 31.6% of the core in the branch predictor's tables, 13.8% in the CSRs and 64-bit counters and
12.4% in the mod-q unit; and with the kernels the clock tree is 42% of the core's power and the registers' internal
power another 38%, because there is no clock gating ([ASIC]). The Datasheet [DSH] summarises these figures.

### Timing-critical paths and what was done about them

The core's longest paths matter for the timing margin at 50 MHz (REQ-FPGA-5) and for the clock of a chip estimate,
not for a higher FPGA clock. On the FPGA, two families dominate the 10 ns measurement ([FM]):

1. **The redirect and counter loop** (24 logic levels, 75% routing): the forwarding compare on `rd_addr_mem`, branch
   resolution, the BTB target, the mispredict, the performance events, and the clock enable of the 64-bit counters.
2. **The mod-q unit's MEM stage** (20 levels): a DSP48 used combinationally, a carry reduction and the result
   multiplexer into `mem_result_wb`.

The changes made so far, each measured (FPGA figures are out-of-context tool estimates; [RM], [FM]):

| Change | Path it addressed | Result |
|---|---|---|
| Multiply moved from EX to MEM | Forwarding into the 32 × 32 multiplier in EX | 58.8 → 64.3 MHz; DSP48 15 → 7 |
| Divider flush only on its control registers | Branch resolution into ~140 operand-register enables | 64.3 → 65.7 MHz |
| CSR results from WB (csr-use interlock) | A peripheral interrupt line into `mip`, read in MEM, forwarded into a branch in EX | 62.2 → 65.6 MHz; 54 fewer LUTs |
| Mod-q quotient for ζ precomputed; one multiplier per stage | Two multipliers and three adders in series in MEM | 47.5 → 63.9 MHz for the unit's first and second versions |
| Two-stage fetch (I-cache block RAM read a cycle ahead) | I-cache read, alignment and next-PC loop (25 → 13 levels) | 64.3 MHz, within noise of 63.9; −938 LUTs; every redirect costs 3 bubbles, not 2 (+1.36% cycles on the kernels) |
| Registered BTB/BHT lookup (tried, PR #38, not merged) | Prediction on the next-PC loop | 62.3 MHz: the lookup moved onto the loop instead of off it; rejected |
| MAC pipelined over EX, MEM and the cycle after; `gsmul2` products in a second MEM cycle; parallel `mq_finish` | The ASIC's worst paths (multipliers behind forwarding, three carry chains in series) | sky130 69 → 88.7 MHz, ASAP7 595 → 781 MHz (routed, tool estimates); FPGA 58.5 → 58.7 MHz; 6 of 70 kernels slower (for example `biquad_mac` +13.1%), ML-KEM-512 Decaps +0.11% |

What remains: on the FPGA, aimed at margin at 50 MHz, step 1a of [FM] (forwarding selects one stage early, branch target in decode, registered CSR read data; the
counter part, events counted a cycle late in 32 + 32-bit counters with a registered carry and exact reads, is built: board top +1.960 ns, soak +1.079 ns, out-of-context Fmax 66.0 MHz, tool estimates, 3 Dec 2026); on the ASIC, the
16 × 16 m · q multiply-add and its 33-bit carry ahead of the finish, within 3% (sky130) of the instruction-address
path. Going further there would take another stage, at a cycle per butterfly.

## Design decisions and alternatives considered

The Basis column says how each alternative was weighed: **built** (the alternative was built and measured in this
project, and the figures come from the documents cited), **reasoned** (the reasoning is recorded in the extension or
design documents), or **comparison** (the usual textbook alternative, stated here to show the trade-off; not built).

| Area | Chosen | Alternative | Basis | Why |
|---|---|---|---|---|
| Fetch | Two stages, block-RAM I-cache read a cycle ahead | One-cycle LUT-RAM fetch | Built | Cut the fetch path from 25 to 13 logic levels and saved 938 LUTs; costs one more bubble per redirect (+1.36% cycles on the kernels) [RM] |
| Predictor lookup | Combinational from `pc_if` | Registered lookup indexed from the next PC | Built | The registered version put the lookup on the next-PC loop: 62.3 MHz against 64.3; not merged [RM] |
| Default predictor | Two-bit counters, 256 entries | gshare; tournament (`BP_KIND` 3, 4) | Built | gshare cuts mispredicts from 14.5% to 4.5% for a few flip-flops, but the whole-set CPI moves by about 0.1%; the two-bit table stays the default and the measured baseline, and gshare is the cheap upgrade [BP] |
| Multiply | One 33 × 33 multiplier in MEM; one-bubble mul-use | In EX | Built | Off the forwarding path: 58.8 → 64.3 MHz and 8 fewer DSP48 slices [RM] |
| CSR results | Read in MEM; a consumer takes them from WB (csr-use bubble) | Forward from MEM | Built | The CSR read multiplexer, with `mip` straight from the peripherals, was the critical path: 62.2 → 65.6 MHz [RM] |
| MAC timing | Products in MEM, acc the cycle after; two-bubble `acc.rd*` | All in EX | Built | The EX version was the slowest path as a chip; +29% ASIC clock for up to +14% cycles on three kernels [FM] |
| Mod-q reduction | One multiplier per stage, ζq′ precomputed, parallel finish | Whole reduction in MEM, in series | Built | The series version dropped the FPGA clock to 47.5 MHz; the finish is proved equal to the series form [LC], [FM] |
| Memories | No reset on the SRAM and cache arrays | Reset everything | Built | Memories accessed in reset processes became flip-flops (about 78k registers); the predictor and register file still are, at 4,224 + 992 flip-flops [RM], [FM] |
| Peripheral access | Uncached window, one bus access per load or store | Cached | Reasoned | A line fill would read registers with side effects (it would clear UART RX valid) [DR] |
| Mod-q arithmetic | Montgomery, q in state, two lanes | Barrett; fixed q | Reasoned | Matches the reference code's twiddle form so results compare directly; any odd q below 2¹⁵ [LC] |
| GF(2⁸) polynomial | In a register | Fixed polynomial | Reasoned | AES and Reed–Solomon use different polynomials [FF] |
| Accumulator access | Only through DSP instructions | A CSR for acc | Reasoned | A CSR acts in MEM, between a MAC's commit and its update; one hazard rule keeps all accesses in order [DSP] |
| Hardware loop | Loop-end instruction resolved as a branch | Fetch-side address range | Reasoned | Spike cannot model an address-range loop; no `lp_end` comparator on the next-PC path [DSP] |
| Address generation | Four address registers with stride | Post-increment loads | Reasoned | A post-increment load writes two registers and the register file has one write port [DSP] |
| Scalar crypto | Ratified Zk encodings | Custom encodings | Reasoned | Compiler and Spike support exist; results comparable with other cores [ZK] |
| Secure boot | Digest compared in hardware; write-once status; fetch gate | Compare in boot-ROM software | Reasoned | A ROM bug cannot turn a mismatch into a match; the properties are proved [SB] |
| Entropy source | Fold of 4 and hardware health tests; conditioning left to software; fail-safe simulation model | A conditioner in hardware | Reasoned | Zkr leaves conditioning to software, and a hidden conditioner can mask a weak source; a synthesised model can never pass as entropy [ES] |
| Atomics | Read then write in MEM with the pipeline held; one-word reservation | Exclusive-access bus | Reasoned | Correct for one hart and no other master; AXI4-Lite has no exclusive access [AX] |
| Branch resolution | In EX, on forwarded operands | Resolve in ID | Comparison | ID would need forwarding into a comparator in decode, on the path that already limits the clock; the cost is 3 bubbles per mispredict |
| Divide | Iterative restoring, 32 steps | Radix-4 or SRT | Comparison | Small, and the same time for all data; divides are rare in the target code |
| D-cache policy | Write-through, write-allocate, one-entry write buffer | Write-back | Comparison | Memory is always current: FENCE.I needs only an I-cache invalidate, the AMO argument is simple, and there is no dirty-line eviction path |
| Bus | AXI4-Lite, one transaction at a time, fixed priority | Full crossbar, bursts | Comparison | Simple, and its VALID/READY properties are proved for all depths; single-beat fills cost about 13 cycles per miss |
| Interrupt point | At the instruction in EX | At the instruction in MEM | Comparison | The instruction in MEM always completes, so nothing runs twice after MRET and an older CSR write is not lost |
| Xbrvdsp state commit | At the EX-to-MEM edge, unless flushed | At WB | Comparison | Precise without a second copy of the state; a younger instruction in EX already sees the update, so back-to-back use needs no forwarding |

## Known limitations and future work

Each open limitation, with its effect and what comes next. Requirement statuses are those of [RS].

| Limitation | Effect | Next |
|---|---|---|
| Timing margin at the 50 MHz board clock below +0.5 ns in two builds: soak with the dashboard +0.220 ns, board top +0.349 ns (REQ-FPGA-5, **Partly met**) | Placement noise or a new feature on the critical path could cost the board clock | Next: step 1a of [FM] (the redirect and counter loop, 22 to 24 logic levels), aimed at margin; each new feature reports its effect on the slack |
| CoreMark 2.66 per MHz at `-O2`, 3.01 at `-O3 -funroll-loops` (8 KB I-cache, call and return prediction), measured in simulation only (REQ-PERF-1, **Partly met**: the 3.0 target is reached in simulation, no board run); Embench-IoT 0.78 per MHz speed (0.75 before call and return prediction, 0.59 with the 2 KB I-cache) and 1.20 size (REQ-PERF-2, **Met**); no CI gate on benchmark cycles (REQ-PERF-4, **Pending**) | Lost cycles in CoreMark are 32% load-use, 29% conditional-branch mispredicts, 15% multiply-use, 13% straddles, 5% jumps, calls and returns; in Embench 22% are instruction-cache misses (55% with the 2 KB I-cache); a slowdown is caught only by reading the printed cycles | Next: the CoreMark board run; a CI job comparing kernel cycles with a committed baseline |
| ML-KEM-512 Decaps 761,315 cycles (8 KB I-cache and call and return prediction; 762,812 before it, 800,126 with the 2 KB I-cache): under the portable-C Cortex-M4 figure (888,653), 1.78 times the hand-optimised one (428,167) (REQ-PERF-3, **Partly met**) | Keccak is about half of Decaps on this core | Next: Keccak acceleration (see below) |
| Chip estimate states the clock (88.7 MHz sky130, 781 MHz ASAP7), area and the extrapolated benchmarks, but not the ASAP7 area in kGE (REQ-ASIC-2, **Partly met**) | The extrapolations rest on simulated cycles and an estimated clock | Next: the ASAP7 area in kGE; slow-corner timing on sky130 and the typical corner on ASAP7 |
| A 4-entry return-address stack and a 64-entry BTB shared by branches and jumps | Calls nested deeper than 4 mispredict the outer returns; jumps take BTB entries from taken branches (CoreMark's conditional mispredicts rise from 8.9% to 10.3%) | A 128-entry BTB was measured (+0.9% CoreMark, +1,175 LUTs and +3,773 flip-flops) and not taken; the BTB in block RAM would change that trade |
| Predictor tables and register file in flip-flops | 4,668 flip-flops on the FPGA (the predictor); 31.6% of the core's area on sky130 | Next: the tables in block RAM indexed from the next PC on the FPGA; SRAM or register-file macros on a chip |
| No clock gating | Clock tree and register power about 80% of the ASIC core's power | Next: gate the BTB, the counters and the DSP and mod-q units when idle |
| Machine mode only; no MMU (REQ-SW-4, Linux on the RTL, **Pending**) | Programs that need virtual memory cannot run | Next: the stages planned in [RS] (Linux already boots on a Linux-capable variant of the QEMU model) |
| Interrupts: one external line (GPIO or UART) and the timer; no MSIP, no interrupt controller, `mtvec` direct mode only; the GPIO interrupt test is pending (REQ-INT-4) | Software demultiplexes the external line | Next: the GPIO interrupt directed test; a PLIC-style controller with the MMU work |
| Unimplemented CSR addresses read 0 and do not trap; WFI is an illegal instruction | Differs from a full privileged implementation | Next: trap on unimplemented CSRs once the lockstep model's CSR set is matched |
| AMO read cycles are counted under event 4, with the mod-q second cycle | The cause split mixes the two for code with AMOs | Next: a separate event |
| Atomics are correct for one hart and no other bus master only | A second hart or DMA would break them | Next (only with such a system): an exclusive-access bus |
| Cache ways and line size are fixed (2 ways, 16 bytes); only the set count is a parameter | Other shapes are explored in the model only [CS] | |
| AXI4-Lite with one transaction at a time and no bursts | Each miss is about 13 cycles of single-word reads; instruction and data traffic do not overlap | |
| UART without FIFO; TX writes while busy are dropped | Software polls STATUS | |
| Zkr ring-oscillator source not measured on the board (REQ-SEC-5, Partly met) | Entropy per bit is an assumption (0.5 bit) | Next: raw-bit capture on the board and the SP 800-90B estimators |
| No debug module (the RISC-V debug specification is not implemented); the test harness is not a debugger | No breakpoints or register inspection on the board | |

### Potential future improvements

The improvements planned, in order, each chosen by what it is measured to gain on the benchmarks (REQ-PERF-1 to 4)
and each kept within the 50 MHz board clock and its margin (REQ-FPGA-2, REQ-FPGA-5). Each gets a number when it is
measured; none is claimed as done.

| Order | Improvement | Why |
|---|---|---|
| 1 | WFI legal in Machine mode and unimplemented CSRs trapping, then the RISC-V architectural tests (RISCOF) as a pass table | What the privileged specification requires; compliance evidence beside the riscv-formal proofs and the Spike lockstep |
| 2 | Keccak acceleration | Keccak is about half of ML-KEM Decaps on this core; a Keccak unit is estimated at about 2.4× on the whole ML-KEM build (an estimate in [LC]; no RTL written) |
| 3 | Memory protection and User mode (PMP or ePMP, `mseccfg`), the standard `mtime` timer and a standard interrupt controller | Isolation of untrusted code; the platform pieces operating systems expect |
| 4 | A RISC-V Debug Module with GDB and OpenOCD, verified with the RISC-V debug tests, and RISC-V Efficient Trace over the board's Ethernet | Breakpoints and register inspection on the board; the Ethernet PHY's 50 MHz reference is the core clock, so trace needs no clock crossing |
| 5 | Security evidence to standard methods: the leakage test scaled to 100,000 traces, the SP 800-90B assessment of the entropy source on board samples, a simulated fault-injection campaign on the secure-boot and Decaps compares | Moves the security results from self-assessment towards standard evidence |
| 6 | Linux in stages (it already boots on the QEMU model), and a measured comparison with a vendor soft core | REQ-SW-4; a reference point for the benchmarks |

### What it would take to use this core in a real product

BRV32P is verified more deeply than most hobby cores, but a core a company could build a product on needs more than a
correct pipeline. Compared with the RISC-V cores already used in products, the gaps are:

| Area | What is missing | Today |
|---|---|---|
| Software ecosystem | Upstream compiler support for the custom instructions; a maintained board support package; ports of the common embedded operating systems | Custom instructions written as `.insn` lines; FreeRTOS ported |
| Debug and trace | A standard debug interface for GDB and commercial probes, and trace | Planned (improvement 6); the test harness is not a debugger |
| Isolation | User mode and memory protection, so untrusted code cannot reach keys or peripherals | Everything runs in Machine mode |
| Standard platform pieces | The RISC-V timer and interrupt controllers that operating systems expect; a debug-visible configuration | Own timer and one external interrupt line |
| Compliance evidence | A published pass of the RISC-V architectural tests | riscv-formal proofs and Spike lockstep |
| Verification closure | Code-coverage closure with every exclusion reviewed, sign-off checklists, runs on a commercial simulator | Functional coverage and mutation on open simulators ([VP]) |
| Physical design | Timing signed off at every process corner, memories as SRAM macros, clock gating, scan chains for manufacturing test, ECC or parity where the application needs it | One corner per kit, predictor tables in flip-flops, no clock gating or scan |
| Security assurance | Countermeasures tested against faults and side channels on silicon; certification (for example Common Criteria or SESIP) by an accredited lab | Self-assessed evidence, simulated leakage |
| Maintenance | Versioned releases, a reuse package (a FuseSoC core file), an issue tracker answered over years, a contribution policy | Apache-2.0 licence with `LICENSE` and `NOTICE` |
