# Xbrvdsp against the standard routes: RV32IM fixed point, soft float, and an F core

Xbrvdsp ([dsp_extension.md](dsp_extension.md)) is a custom extension: a 40-bit multiply-accumulate, saturating and
packed arithmetic, address generators and a hardware loop. A team building a signal-processing product on RISC-V
would not start there. It would first ask what the standard ISA gives: fixed point in plain C on RV32IM, float in C
with no FPU (soft float), or a core with the F extension. This page puts the four side by side on the same four
kernels, computing the same filters on the same samples, and adds accuracy, code size and area.

**What is measured and what is estimated.** Three of the four versions are **measured** in RTL simulation (Icarus
12, cycle-exact for the RTL). BRV32P has no FPU, so the fourth, float32 on an RV32IMF core, is an **estimate**:
exact dynamic instruction counts from Spike, timed by a stated model of a small in-order FPU. Every number below
says which it is.

## Summary

Cycles for each whole kernel, warm caches; in brackets, cycles per unit of work and the speed-up over RV32IM
fixed point. Columns 1 to 3 are **measured** on the RTL; column 4 is **estimated** (FP latency 3; the range is
latency 2 to 4).

| Kernel | 1. RV32IM fixed point, plain C (measured) | 2. Xbrvdsp fixed point (measured) | 3. float32, soft float (measured) | 4. float32 on RV32IMF (**estimated**) |
|---|--:|--:|--:|--:|
| FIR, 16 taps × 64 outputs | 9,465 (9.24 per tap) | **3,300** (3.22; **2.87x**) | 243,379 (237.7; 0.039x) | 6,964 (6.80; 1.36x) |
| Energy (dot product), 256 samples | 2,851 (11.14 per sample) | **298** (1.16; **9.57x**) | 59,494 (232.4; 0.048x) | 1,074 (4.20; 2.65x) |
| Biquad, 2 sections × 256 samples | 15,963 (31.18 per sample-section) | **8,807** (17.20; **1.81x**) | 619,806 (1,210.6; 0.026x) | 9,358 (18.28; 1.71x); 7,822 to 11,917 |
| FFT, 64-point complex | 11,802 (61.47 per butterfly) | **6,496** (33.83; **1.82x**) | 273,154 (1,422.7; 0.043x) | 8,117 (42.28; 1.45x) |
| **SNR against float64** (FIR / energy / biquad / FFT) | 87.1 / exact / 74.4 / 60.0 dB | the same (identical outputs) | 145.1 / 153.8 / 135.8 / 142.4 dB | 147.4 / 153.8 / 139.4 / 143.9 dB |
| **`.text`** (FIR / energy / biquad / FFT) | 96 / 54 / 178 / 396 B | 198 / 58 / 136 / 250 B | 126 / 76 / 220 / 404 B + 2,216 B of libgcc | 56 / 32 / 114 / 246 B |
| **Area** | (baseline) | +12.3 kGE (DSP unit 8.6) | none | about +48 kGE (derived from a published FPU; see Area) |

The findings in one paragraph each:

- **Xbrvdsp is the fastest on every kernel at the nominal FP latency**, by 2.1x (FIR), 3.6x (energy), 1.06x
  (biquad) and 1.25x (FFT) over the RV32IMF estimate. The biquad is the exception within the range: with an FP
  latency of 2 the F core would be 1.13x faster than Xbrvdsp, with 4 it would be 1.35x slower. Where it wins big, the gain comes from the
  addressing and loop half of the extension, not the MAC: the MAC alone (`fir_mac`) gives the FIR only 1.18x.
- **An F core would get most of the way with standard tools**: 1.4x to 2.7x over RV32IM fixed point from plain C,
  with float's dynamic range and 135 to 154 dB of SNR. On the biquad it is level with Xbrvdsp to within the
  latency assumption. Its cost is roughly four times Xbrvdsp's logic.
- **Soft float is not an option for signal processing on this core**: 21x to 39x slower than RV32IM fixed point
  (measured), because each float add or multiply is a call into libgcc of about 115 to 145 cycles on average.
- **Accuracy**: Q15 fixed point gives 60 to 87 dB here (the FFT lowest, because it halves at each stage), against
  135 to 154 dB for float32. The 40-bit accumulator makes the sum of squares exact, which float32 is not.


## Method

### The kernels

| Kernel | What it computes | Work unit |
|---|---|---|
| `fir` | 16-tap low-pass FIR, 64 outputs, y[n] = Σ h[k] x[n+k] | tap (1,024) |
| `energy` | sum of squares of 256 samples: a dot product of a vector with itself | sample (256) |
| `biquad` | two second-order sections in cascade (4th-order Butterworth low-pass), direct form I, 256 samples | sample per section (512) |
| `fft` | 64-point complex radix-2 FFT, decimation in time: bit-reversed copy, then 6 stages | butterfly (192) |

The inputs are `gen_data.py`'s (fixed LCG seeds), the same as the existing DSP benchmarks. For the float versions
each Q15 sample q becomes q / 2^15 and each coefficient its Q15 or Q14 integer over 2^15 or 2^14; all of these
conversions are exact in float32, so **every version filters the same samples with the same coefficients**. Two
differences are inherent to the number formats and are kept on purpose: the fixed-point FFT halves at every stage
(it computes DFT / 64, so that no value overflows 16 bits), where the float FFT does not scale; and the fixed-point
FFT's twiddles are Q15, the float FFT's float32.

### The four versions

| # | Version | Source | Build | Cycles |
|---|---|---|---|---|
| 1 | RV32IM, fixed point (Q15/Q14, 32- and 64-bit integer accumulators), plain C | `dsp.c`: `fir_q15`, `energy_q15`, `biquad_q14`, `fft_bitrev` + `fft_stages` | `-O2 -march=rv32imac_zicsr -mabi=ilp32` | **measured** (RTL) |
| 2 | Xbrvdsp, fixed point: the fastest kernel of each from [dsp_extension.md](dsp_extension.md) | `dsp.c`: `fir_q15_lp` (`dmac` + address generators + hardware loop), `energy_q15_lp`, `biquad_q14_mac`, `fft_bitrev_agu` + `fft_stages_packed` | the same (custom instructions through `.insn`) | **measured** (RTL) |
| 3 | float32 in C, soft float: libgcc's `__addsf3`, `__subsf3`, `__mulsf3` | `dspcmp_float.c` | the same, `-lgcc` | **measured** (RTL) |
| 4 | float32 in C on an RV32IMF core | `dspcmp_float.c`, the same source | `-O2 -march=rv32imafc_zicsr -mabi=ilp32f` (GCC fuses a·b + c into `fmadd.s`, its default) | **estimated** (Spike counts + model) |

The program is `tests/bench/dspcmp.c`. It includes `dsp.c` for the fixed-point kernels (its `main` is renamed and
dropped by the linker), so versions 1 and 2 are the existing benchmark code, not copies. Each fixed-point kernel
runs twice, cold and then warm, and the warm run is timed between `BENCH_MARK` instructions (`+marks=` in the
testbench gives the cycle at which each retires). Soft float is slow to simulate, so its warm-up is a short call
of the same kernel (which brings the kernel and libgcc into the instruction cache and trains the branch
predictor) and a pass that reads the inputs into the data cache; then the full-size run is timed once.

Every result is checked in the program: the fixed point against `gen_data.py`'s integer model, exactly (versions 1
and 2 give identical outputs); the soft float bit for bit against `gen_dspcmp.py`'s float32 model (numpy float32
operations in the C order, round to nearest even); the F build to a tolerance, because `fmadd.s` rounds once
where the soft-float sum of a product rounds twice. The RTL program also runs on Spike with the Xbrvdsp model
and the two commit logs are compared instruction by instruction (`tests/isa/lockstep.py`).

Core configuration: the default BRV32P of `main` at `2a858e6` (2 KB two-way I- and D-caches, 16-byte lines,
write-through D-cache with a one-entry write buffer, 2-bit branch predictor with a 64-entry BTB, 64 KB SRAM in the
testbench). GCC 13.2.0 (Ubuntu 13.2.0-11ubuntu1+12), `-O2 -falign-loops=4 -ffunction-sections -fdata-sections`,
linked with `--gc-sections`.

### The F estimate

There is no F hardware here, so version 4 is timed by `tests/bench/dspcmp_model.py`, a trace-driven model:

1. **Exact instruction stream.** The F build runs on Spike (`--isa=rv32imafc_zicsr`, `--log-commits`); the model
   walks the committed instructions, so every branch outcome and every instruction is the real one. The program
   counter of each is looked up in the disassembly for its class and registers.
2. **BRV32P's integer pipeline, as measured.** One instruction issues per cycle, in order. Load-use and mul-use
   cost one bubble each and a mispredicted branch three (all measured by `tests/bench/cpi_micro.S`,
   [cpi_breakdown.md](cpi_breakdown.md)); JAL and JALR cost three every time, as they did before the core gained call and return prediction (3 Dec 2026; the model and its figures are for the core before it);
   the branch predictor is modelled exactly as `rtl/core/branch_predictor.v`'s default (256 two-bit counters by
   pc[8:1], reset weakly not-taken, a 64-entry tagged BTB by pc[6:1]); a redirect onto a 32-bit instruction at 2
   mod 4 costs one more (the straddle). The two caches are modelled as built (2 KB, two-way, 16-byte lines,
   LRU, write-allocate), with the mean miss penalties measured in [cache_sweeps.md](cache_sweeps.md): 14 cycles
   for an instruction miss, 13 for a data miss. Stores go through a one-entry write buffer
   (`rtl/cache/dcache.v`): a store waits while the previous one drains, which takes W cycles. W is the model's one
   fitted parameter (4 cycles, below).
3. **An assumed FPU**, of the kind small in-order 32-bit cores attach beside EX:

   | Operation | Assumed timing |
   |---|---|
   | `fadd.s`, `fsub.s`, `fmul.s`, `fmadd.s`, `fmsub.s`, `fnmadd.s`, `fnmsub.s` | pipelined, one per cycle, **latency L = 3** (range **2 to 4** shown) |
   | `fdiv.s`, `fsqrt.s` | iterative, 16 cycles, blocking (none of the kernels divides) |
   | compares, min/max, sign injection (`fmv.s` is `fsgnj.s`), moves, conversions | latency 2 |
   | `flw`, `fsw` | as `lw` and `sw`: one load-use bubble; through the write buffer |

   A dependent instruction waits until its sources are ready, so L enters only where the code has a chain of
   dependent float operations.
4. **The model is checked against the RTL first.** The same model runs on the Spike log of the RTL program, and
   is compared with the measured cycles on every window that uses neither Xbrvdsp nor FP: the five plain
   fixed-point windows and the five soft-float ones (soft float is integer code, and full of calls, so it tests
   the jump and branch costs hard). The table below gives the error of each.

Not modelled: misses that queue behind each other, any structural hazard on the FP register file (a second write
port for late FP results is assumed), and any effect an FPU would have on the clock rate. The F build warms up as
the fixed point does, with a full-size run before the timed one.

### The model against the RTL

The model's cycles against the measured ones, on the windows with no Xbrvdsp and no FP (the fitted write-buffer drain is the only parameter chosen to fit; every other cost is the RTL's, measured elsewhere). Both are for the same instruction stream: the RTL and Spike retire the same 999,155 instructions (lockstep MATCH).

Write-buffer drain fitted: 4 cycles (total absolute error over the windows, by drain time: 1: 103,221, 2: 80,334, 3: 46,496, 4: 11,177, 5: 27,118, 6: 68,388).

| window | instructions | RTL cycles (measured) | model cycles | error |
|---|--:|--:|--:|--:|
| fir, RV32IM fixed point | 8,146 | 9,465 | 9,467 | +0.0% |
| energy, RV32IM fixed point | 2,572 | 2,851 | 2,866 | +0.5% |
| biquad, RV32IM fixed point | 13,869 | 15,963 | 15,964 | +0.0% |
| fft bit-reversed copy, RV32IM | 938 | 1,272 | 1,273 | +0.1% |
| fft stages, RV32IM fixed point | 9,380 | 10,530 | 10,517 | -0.1% |
| fir, soft float | 171,105 | 243,379 | 244,112 | +0.3% |
| energy, soft float | 45,529 | 59,494 | 59,495 | +0.0% |
| biquad, soft float | 436,725 | 619,806 | 615,829 | -0.6% |
| fft bit-reversed copy, float32 | 1,066 | 1,582 | 1,569 | -0.8% |
| fft stages, soft float | 165,238 | 271,572 | 265,151 | -2.4% |

Largest error 2.4%. The fixed-point windows are within 0.5%; the soft-float FFT stages, the worst, are 2.4% under the RTL (misses that queue behind each other are not modelled).


### Accuracy

The signal-to-noise ratio of each version's output against a float64 reference computed from the same inputs and
the same coefficients, 10 log10(Σ ref² / Σ (out − ref)²), on all outputs (`gen_dspcmp.py snr`). For the FFT the
reference is numpy's DFT with exact twiddles, and each version's output is scaled back to it (the fixed point by
64). The fixed-point outputs are the integer models the RTL is checked against bit for bit, so they are the RTL's
outputs; the soft-float outputs are the float32 model, also checked bit for bit; the F-build outputs are read from
Spike's commit log (the last value stored to each output word).

### Code size

`.text` bytes of each kernel's functions (`nm -S`), not counting `main` or the test harness. Soft float also
links libgcc's routines, counted once, separately.

## Results

### fir: 16-tap FIR, 64 outputs

| version | cycles | basis | per tap | speed-up vs RV32IM | SNR (dB) | .text (bytes) |
|---|--:|---|--:|--:|--:|--:|
| RV32IM fixed point (plain C) | 9,465 | measured (RTL) | 9.24 | 1.00x | 87.1 | 96 |
| Xbrvdsp fixed point | 3,300 | measured (RTL) | 3.22 | 2.87x | 87.1 | 198 |
| float32, soft float (libgcc) | 243,379 | measured (RTL) | 237.67 | 0.04x | 145.1 | 126 |
| float32 on RV32IMF | 6,964 | estimated (model; FP latency 2-4: 6,964-6,964) | 6.80 | 1.36x (1.36-1.36) | 147.4 | 56 |

### energy: sum of squares (a dot product), 256 samples

| version | cycles | basis | per sample | speed-up vs RV32IM | SNR (dB) | .text (bytes) |
|---|--:|---|--:|--:|--:|--:|
| RV32IM fixed point (plain C) | 2,851 | measured (RTL) | 11.14 | 1.00x | exact | 54 |
| Xbrvdsp fixed point | 298 | measured (RTL) | 1.16 | 9.57x | exact | 58 |
| float32, soft float (libgcc) | 59,494 | measured (RTL) | 232.40 | 0.05x | 153.8 | 76 |
| float32 on RV32IMF | 1,074 | estimated (model; FP latency 2-4: 1,074-1,074) | 4.20 | 2.65x (2.65-2.65) | 153.8 | 32 |

### biquad: two-section biquad IIR, 256 samples

| version | cycles | basis | per sample per section | speed-up vs RV32IM | SNR (dB) | .text (bytes) |
|---|--:|---|--:|--:|--:|--:|
| RV32IM fixed point (plain C) | 15,963 | measured (RTL) | 31.18 | 1.00x | 74.4 | 178 |
| Xbrvdsp fixed point | 8,807 | measured (RTL) | 17.20 | 1.81x | 74.4 | 136 |
| float32, soft float (libgcc) | 619,806 | measured (RTL) | 1210.56 | 0.03x | 135.8 | 220 |
| float32 on RV32IMF | 9,358 | estimated (model; FP latency 2-4: 7,822-11,917) | 18.28 | 1.71x (1.34-2.04) | 139.4 | 114 |

### fft: 64-point complex FFT (bit-reversed copy + 6 radix-2 stages)

| version | cycles | basis | per butterfly | speed-up vs RV32IM | SNR (dB) | .text (bytes) |
|---|--:|---|--:|--:|--:|--:|
| RV32IM fixed point (plain C) | 11,802 | measured (RTL) | 61.47 | 1.00x | 60.0 | 396 |
| Xbrvdsp fixed point | 6,496 | measured (RTL) | 33.83 | 1.82x | 60.0 | 250 |
| float32, soft float (libgcc) | 273,154 | measured (RTL) | 1422.68 | 0.04x | 142.4 | 404 |
| float32 on RV32IMF | 8,117 | estimated (model; FP latency 2-4: 8,117-8,117) | 42.28 | 1.45x (1.45-1.45) | 143.9 | 246 |

Soft float also links libgcc's __addsf3, __subsf3, __mulsf3, __clzsi2: 2,216 bytes of .text, shared by all four kernels.

### For context: the MAC alone (measured, RTL)

| kernel | cycles | per unit |
|---|--:|--:|
| fir_mac (the MAC alone) | 8,052 | 7.86 per tap |
| energy_mac (the MAC alone) | 1,317 | 5.14 per sample |

### The F build's instructions (Spike, exact)

| kernel | instructions | fp-arith | fp-other | fp-load | fp-store | integer |
|---|--:|--:|--:|--:|--:|--:|
| fir | 6,735 | 1,024 | 64 | 2,048 | 64 | 3,535 |
| energy | 1,036 | 256 | 1 | 256 | 1 | 522 |
| biquad | 6,699 | 2,560 | 2,056 | 522 | 512 | 1,049 |
| fft | 5,751 | 1,536 | 0 | 1,152 | 768 | 2,295 |

F-build outputs that differ in any bit from the soft-float ones (fmadd rounds once): fir 14, biquad 196, energy 0, fft 54.

![Cycles per unit of work for the four versions](img/dsp_vs_standard.svg)


## Area

The cost side, from the per-module synthesis on sky130 in [asic_estimate.md](asic_estimate.md) (Yosys, the
`sky130_fd_sc_hd` library, hierarchy kept, before placement; a **tool estimate**). One NAND2 equivalent (GE) is
`sky130_fd_sc_hd__nand2_1`, 3.7536 µm².

| Block | Area (µm², sky130) | kGE |
|---|--:|--:|
| DSP unit (`dsp_unit`: two 16×16 multipliers, the 40-bit accumulator, round/shift/saturate, `sadd`, packed halving add/subtract, `pk16`) | 32,300 | **8.6** |
| Address generators (`agu`: four address registers, bit-reversed mode) | 9,762 | 2.6 |
| Hardware loop (`loop_unit`) | 3,936 | 1.0 |
| **Xbrvdsp in all** | 45,998 | **12.3** |
| For scale: the register file (32 × 32 bits in flip-flops) | 46,641 | 12.4 |
| For scale: the whole core | 565,574 | 150.7 |

**A small single-precision FPU, from a published source.** Mach et al., *FPnew: An Open-Source Multiformat
Floating-Point Unit Architecture for Energy-Proportional Transprecision Computing*, IEEE TVLSI 29(4), 2021
(arXiv:2007.01530), Section IV-A, integrate their FPU into RI5CY, a 32-bit four-stage in-order RISC-V core, in
GlobalFoundries 22FDX, and report:

- "The total area of the RI5CY core with TP-FPU is 147 kGE, of which the FPU occupies 69 kGE (47%)" (1 GE ≈
  0.199 µm² in that technology). That FPU supports FP32, FP16 and bfloat16, scalar and packed, with **no divide or
  square root** (disabled in that build), one pipeline stage, and **no separate FP register file**: float values
  live in the integer register file.
- "Compared to a standard RI5CY core with support for only FP32, area increases by 29%."

From these two statements (a derivation here, not a figure the paper gives): an FP32-only RI5CY is about
147 / 1.29 ≈ 114 kGE, and the rest of the core is 147 − 69 = 78 kGE, so its **FP32-only FPU is about 36 kGE**,
again without divide and square root, and without an FP register file. The standard F extension also needs its 32
FP registers: on BRV32P, in the same flip-flop style as its integer register file, that is about another
**12.4 kGE**. So F on this core would cost of the order of **48 kGE plus a divider**, against **8.6 kGE** for the
DSP unit and **12.3 kGE** for the whole of Xbrvdsp: roughly four times as much logic. Gate equivalents carry
across processes only roughly (the cell libraries, and the timing pressure behind each synthesis, differ), so
treat this as a factor, not a measurement.

The same paper gives a figure that bears on energy: in that system, an FP32 FMA costs 3.9 pJ in the FPU against
1.0 pJ for RI5CY's 32-bit integer multiply-accumulate in its own unit (Section IV-A); at system level the two
versions of a filtering kernel used 22.2 and 21.2 pJ per cycle, because the memories and the rest of the core
dominate. No energy is measured for BRV32P here.

## The standard alternative to a custom extension: the P extension

RISC-V's own answer to Xbrvdsp is the P (packed SIMD) extension. Its status, read from the task group's
repository (github.com/riscv/riscv-p-spec) on 2 December 2026: **version 0.6, in the "Developed" state**. The
Packed SIMD Task Group approved the Development Milestone on 28 September 2026, the Unprivileged ISA Committee chair
confirmed it on 4 October 2026, and the specification is in the Stabilization phase (an internal-review build was
released on 28 October 2026; the last commits are from 22 November 2026). The release notes say that changes are
still expected and that "an implementation of this version will likely not conform to the ratified standard". It
is **not ratified**. GCC and LLVM carry experimental support for earlier drafts. BRV32P does not implement P (the "P" in the core's name stands for pipelined), and its `misa` P bit is clear.

Where P (v0.6) covers what Xbrvdsp does:

| Xbrvdsp | P v0.6 (RV32) | Difference |
|---|---|---|
| `mac` (acc += lo × lo) | `macc.h00 rd, rs1, rs2` (rd += lo × lo) | P accumulates in a general register, 32 bits, no guard bits |
| `dmac` (acc += lo × lo + hi × hi) | `pm2adda.h` (32-bit) or `pm2wadda.h` (64-bit sum in a register pair) | the 64-bit form needs an even/odd register pair, read and written each time |
| `msu` (acc −= lo × lo) | no single-product subtracting accumulate in the v0.6 list; `pm2suba.h` adds lo × lo and subtracts hi × hi | the biquad's feedback terms would be negated coefficients with `macc.h00`, or packed pairs with `pm2adda.h` |
| 40-bit accumulator with `acc.rdh` (round, shift, saturate in one instruction) | 64-bit pair accumulate (`wmacc`, `pm2wadda.h`), then `srari`/`pnsrari` (rounding shift) and `sati` (saturate) | two or three instructions where Xbrvdsp has one; no separate accumulator state to save on a context switch |
| `sadd` (saturating add) | `sadd`, `psadd.h` | the same operation |
| `radd16`, `rsub16` (packed halving add/subtract) | `paadd.h`, `pasub.h` | the same operation |
| `pk16` | Zbkb `pack` on RV32 | the same operation |
| Q15 rounded multiply | `mulhr`, `pmulhr.h` | P has it; Xbrvdsp goes through the accumulator |
| address generators, bit-reversed mode | none | P is arithmetic only |
| hardware loop (`lp.setup`, `dmac.lp`) | none | no standard RISC-V extension has one |
| 8-bit packed operations | `padd.b`, `pm4adda.b`, … | Xbrvdsp has none |

So P overlaps Xbrvdsp's **arithmetic**: the multiply-accumulate, saturation, and packed halving add/subtract that
the FIR inner product, the biquad and the FFT butterfly use, and adds much that Xbrvdsp lacks (8-bit lanes, many
saturating and widening forms). It does not cover the **addressing and loop** half of Xbrvdsp. On the FIR, those
are a large part of the gain: `fir_mac` (the MAC alone) takes 8,052 cycles against 3,300 for `fir_lp`
(measured, below). A P core with BRV32P's pipeline would sit near `fir_dmac`'s figure on the FIR (two taps per
instruction, pointers stepped by ordinary `addi`; 3,856 cycles in the README's benchmark table, measured), not at
`fir_lp`'s. This is a reading of the
specification, not a measurement: no P build is run here.

## Discussion

### When the custom fixed-point extension wins

- **Cycles, on loops whose cost is addressing and loop control.** The energy kernel is the clearest case: the
  Xbrvdsp loop (`lp.setup`, two `lw.a`, `dmac`, `dmac.lp`) does four samples in about 4.6 cycles, against 4.2
  cycles **per sample** for the F estimate, whose loop is `flw`, `fmadd.s`, `addi`, `bne`. The F core does one
  multiply-add per instruction on one sample; `dmac` does two products per instruction, on two 16-bit samples
  from one 32-bit load, and the address generators and the hardware loop remove the other instructions. The FIR
  is the same story at 2.1x.
- **Area and energy.** 12.3 kGE for all of Xbrvdsp against roughly 48 kGE for an FP32 unit with its register
  file (derived; see Area), on a core of about 151 kGE. In the FPnew measurement an FP32 FMA costs about four
  times the energy of a 32-bit integer MAC in its unit, although at system level the gap shrinks to a few per cent.
- **Determinism.** Integer arithmetic gives the same bits on every run, compiler and core: the RTL here matches
  `gen_data.py`'s Python model bit for bit, which makes golden-vector testing trivial. The F build's results
  already differ from the soft-float ones in 264 output values, only because GCC chose to fuse some products
  into `fmadd.s` (each fused result rounds once where the unfused one rounds twice). A float pipeline has to be
  verified to a tolerance, and its results depend on compiler flags (`-ffp-contract`, `-ffast-math`).
- **Exact wide accumulation.** The 40-bit accumulator holds 256 full-scale Q15 products exactly: the energy is
  exact in fixed point, and 153.8 dB in float32 (a 24-bit mantissa adding 256 terms).

### When F wins

- **Dynamic range.** Float32 holds 135 to 154 dB of SNR on these kernels with no thought about scaling. The fixed
  point needed it everywhere: Q14 coefficients for the biquad so that they fit, headroom at the input (half scale)
  for the biquad's overshoot, a halving at every FFT stage, each of which drops a bit, on a quarter-scale
  input (60 dB at the end). A signal 40 dB quieter loses 40 dB of SNR in fixed point and nothing in
  float.
- **Development effort.** The float kernels are the textbook C, compiled. The Xbrvdsp kernels are inline asm,
  hand-scheduled (four loads ahead of two `dmac`s), with a shifted copy of the taps for odd outputs, alignment
  rules, and a hardware loop that must be one asm statement. Every new algorithm costs that again, and its
  fixed-point scaling has to be designed and tested against a float model first.
- **Standard toolchain and ecosystem.** F is in every RISC-V compiler, debugger, RTOS port and library (CMSIS-DSP-style
  float paths, auto-vectorisers later moving to V), and any engineer can maintain it. Xbrvdsp is reached through
  `.insn`, has a Spike model in this repository only, and its accumulator is extra state for the RTOS to save
  (the FreeRTOS port here does it: [rtos.md](rtos.md)).
- **Recursive filters, nearly.** On the biquad the F estimate is close to Xbrvdsp: Xbrvdsp is 1.06x faster at FP
  latency 3, the F core 1.13x faster at latency 2, Xbrvdsp 1.35x faster at 4. DF-I's feedback makes each output wait for the previous one, so neither gets much from its
  throughput, and the F core is spared the rounding and saturation steps.

### On this core in particular

- **The FFT is store-bound for F.** The float butterfly stores four words (two complex values); the packed Q15
  butterfly stores two. BRV32P's write-through data cache has a one-entry write buffer, so back-to-back stores
  wait: the F estimate is 7,477 to 8,757 cycles for a write-buffer drain of 3 to 5 cycles (4 fitted). A write-back
  cache or a deeper buffer would help the F build more than the fixed-point one.
- **FP latency barely matters for three of the four kernels.** GCC's schedule puts enough independent work between
  dependent FP operations (the FIR's `fmadd.s` chain is six instructions apart, the energy's four), so the
  estimate is the same for latency 2, 3 and 4. Only the biquad's recursion exposes it.

### What a product team would choose

For a **fixed-function product** (a hearing aid, a motor or power-converter controller, an audio codec, a
sensor front end) with known signal levels, a long production life and a cost or battery target, the custom
fixed-point route wins: about 2x to 10x the throughput per MHz on the inner loops, a quarter of the extra logic of
an FPU, lower energy per operation, and bit-exact results that are easy to verify. The price is a small team of
DSP specialists writing and maintaining the kernels, and an ISA extension the team owns forever. Here the right
move would be to **adopt the P extension's arithmetic once it is ratified** (it covers the MAC, saturation and
packed halving operations with standard encodings and compiler intrinsics) and keep only what P lacks, the
address generators and the hardware loop, as a small custom extension.

For a **general-purpose or algorithm-heavy product** (sensor fusion, control loops with wide dynamic range, ML
pre-processing, anything whose algorithms change after launch), the team would choose **F**: plain C, standard
tools and libraries, no scaling design, at 1.4x to 2.7x of fixed point's speed on these kernels, and between level with and 3.6x
behind the custom extension. Soft float is never the answer for signal processing on a core like this one.

Many teams do both: F for the control and algorithm code, and a few fixed-point kernels on a DSP extension for the
one hot loop that sets the clock rate or the battery life.


## What this does not show

- **Version 4 is an estimate, not a measurement.** Its instruction counts are exact (Spike); its cycles come from a
  model whose integer part is checked against the RTL (largest error 2.4% on the check windows) and whose FPU
  part is assumed. A real FPU could also cost clock rate: none was synthesised.
- **One FPU design point.** The range shown is the FP latency, 2 to 4 cycles, with every other assumption fixed
  (and, for the FFT, the write-buffer drain, 3 to 5 cycles: 7,477 to 8,757);
  an FPU without a fused multiply-add, or with a shared register file (Zfinx), would give different counts.
- **The kernels are small and warm.** Four kernels, 64 to 1,024 operations each, with the data in the cache. Larger
  problems would add cache misses to every version alike; the STFT application ([stft_demo.md](stft_demo.md))
  shows a whole-application speed-up of 1.39x for Xbrvdsp where the 64-point FFT kernel shows more.
- **Hand-tuned against compiled.** The Xbrvdsp kernels use inline asm and were tuned on this core; the float
  kernels are plain C straight from the compiler. A tuned float FIR or FFT (unrolled, software-pipelined) would
  narrow the gaps that come from loop overhead, on either side.
- **Accuracy on these inputs only.** The SNR depends on the signal level and on the filter: full-scale random
  inputs here, a quarter of full scale for the FFT. Fixed point loses at low levels, where float does not.
- **Area is from a synthesis before placement, and the FPU figure is derived across processes.** No energy is
  measured for BRV32P.
- **No P extension build.** The P comparison is from the specification text.
- **Soft float's warm-up differs**: a short call rather than a full run (see Method). It touches every code path
  the full run uses, but the full run's own first iterations still train a few branch-predictor entries.

## Reproduce

```bash
tests/bench/run_dspcmp.sh            # build, RTL run (Icarus, about 25-50 minutes), Spike runs, lockstep, report
PLOT=doc/img tests/bench/run_dspcmp.sh   # the same, and redraw doc/img/dsp_vs_standard.svg
```

Needs `riscv64-unknown-elf-gcc` with the `rv32imac/ilp32` and `rv32imafc/ilp32f` multilibs, Icarus (or
`SIM=verilator`, which needs a heavy-job slot on the shared machine), Spike and the Xbrvdsp model
(`tools/spike_xbrvdsp/build.sh`), and python3 with numpy and matplotlib. The report is written to
`tests/bench/build/dspcmp/report.md` and `report.json`.

| File | Role |
|---|---|
| `tests/bench/dspcmp.c` | the program: dsp.c's fixed-point kernels, the float32 kernels, markers and checks |
| `tests/bench/dspcmp_float.c`, `dspcmp.h` | the float32 kernels |
| `tests/bench/gen_dspcmp.py` | float32 inputs and expected results; the SNR table |
| `tests/bench/dspcmp_model.py` | the timing model (integer pipeline, predictor, write buffer, assumed FPU) |
| `tests/bench/dspcmp_report.py` | the model check, the estimate, the tables and the chart |
| `tests/bench/run_dspcmp.sh` | runs it all |
| `tests/bench/crt.S` | turns the FPU on (`mstatus.FS`) in a hardware-float build only; every other build assembles as before |

**For the site** (not edited here): a drawer could carry the summary table, the chart, and three lines: Xbrvdsp is
2.9x (FIR), 9.6x (energy), 1.8x (biquad and FFT) faster than plain RV32IM fixed point, measured; an F core is
estimated at 1.4x to 2.7x from plain C, at about four times the extension's area; soft float is 21x to 39x slower than
fixed point, measured. Plus the SNR row, and a pointer to the P-extension section.
