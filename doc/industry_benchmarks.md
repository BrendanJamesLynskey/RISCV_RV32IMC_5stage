# Industry-standard benchmarks: CoreMark and Embench IoT

BRV32P's own kernels ([cpi_breakdown.md](cpi_breakdown.md)) show what the extensions buy; they cannot be
compared with another core. CoreMark and Embench IoT can: both are run by other projects under published rules,
both report a figure per MHz, and Embench also reports code size. This page gives the method, the results, and
where the lost cycles go.

**CoreMark has been run on the board** (5 Dec 2026): 2.73 CoreMark/MHz at `-O2` and 3.12 at
`-O3 -funroll-loops`, both validated, in runs of over 10 seconds; see [CoreMark on the board](#coremark-on-the-board).
Every other figure on this page is from RTL simulation (Verilator, cycle-exact for the RTL).

## Results

| Benchmark | Result | Conditions |
|---|---|---|
| CoreMark 1.0 | **2.66 CoreMark/MHz** (`-O2`) | 2K performance run, 100 iterations, 376,253 cycles per iteration; validation run passes (2.649). 2.56 before call and return prediction |
| CoreMark 1.0 | 3.01 CoreMark/MHz (`-O3 -funroll-loops`) | 332,283 cycles per iteration; validation run passes (3.002). 2.91 before call and return prediction |
| CoreMark 1.0, on the board | **2.73 CoreMark/MHz** (`-O2`), 3.12 (`-O3 -funroll-loops`) | With the B extension; Nexys A7 at 50 MHz, 2,000 iterations (14.7 s and 12.8 s), validated; board measurement, 5 Dec 2026 ([below](#coremark-on-the-board)) |
| Embench IoT 1.0, speed | **0.78 per MHz** (geometric SD 1.51; one-SD range 0.52 to 1.17) | 19 of 19 benchmarks, `-O2`, relative to Embench's Cortex-M4 reference; 39.0 at the 50 MHz board clock (0.75 before call and return prediction, 0.59 with the earlier 2 KB I-cache) |
| CoreMark 1.0, with the B extension | 2.74 CoreMark/MHz (`-O2`), 3.13 (`-O3 -funroll-loops`) | the B build (`-march=rv32imac_zicsr_zba_zbb_zbs`), 365,268 and 319,265 cycles per iteration; validation passes (2.724, 3.126) and matches Spike; [below](#before-and-after-the-b-extension) |
| Embench IoT 1.0, speed, with the B extension | 0.81 per MHz (geometric SD 1.53) | 19 of 19 benchmarks, `-O2` with B (0.78 without) |
| CoreMark 1.0 and Embench IoT, with Zcb and Zicond added to the B build | 2.76 and 3.09 CoreMark/MHz, Embench 0.81 | Zcb is a size feature: `.text` -3.3% (`-O2`); speed +1.0% at `-O2`, -1.4% at `-O3 -funroll-loops`, a layout effect; [below](#before-and-after-zcb-and-zicond) |
| Embench IoT 1.0, size | **1.20** (geometric SD 1.17) | 19 of 19, `-Os` with Embench's dummy libraries, `.text` relative to the reference (smaller is better) |

In the EEMBC reporting form (simulation):

    CoreMark/MHz 1.0 : 2.66 / GCC 13.2.0 -O2 -march=rv32imac_zicsr -mabi=ilp32 / Stack, on-chip SRAM 1:1, 8 KB 2-way I-cache and 2 KB 2-way D-cache 1:1
    CoreMark/MHz 1.0 : 3.01 / GCC 13.2.0 -O3 -funroll-loops -march=rv32imac_zicsr -mabi=ilp32 / Stack, on-chip SRAM 1:1, 8 KB 2-way I-cache and 2 KB 2-way D-cache 1:1

The CoreMark figure meets the specification's 2.5 target (REQ-PERF-1; VexRiscv, another five-stage RV32 core,
publishes 2.30 to 2.57), and the fastest configuration reaches the 3.0 target in simulation (3.01 at `-O3
-funroll-loops`; 2.91 before call and return prediction, [below](#before-and-after-call-and-return-prediction)). The
Embench figure is lower than CoreMark suggests, mainly because of the soft-float benchmarks (below). With the
earlier 2 KB instruction cache it was 0.59 per MHz, and the I-cache was 55% of the lost cycles: that finding is
what set the cache's size, now 8 KB ([Before and after the 8 KB I-cache](#before-and-after-the-8-kb-i-cache)).

## Method and conditions

| Item | Setting |
|---|---|
| Core | BRV32P default build of this branch: 5-stage in-order RV32IMAC (Zicsr, Zicntr, Zihpm); the DSP and crypto extensions are present but no benchmark uses them |
| Clock and memory | One clock: on-chip SRAM (block RAM on the board) behind the AXI4-Lite fabric, 1:1 with the core; 8 KB two-way instruction cache and 2 KB two-way write-through data cache, 16-byte lines, both on (the I-cache default was 2 KB until 2 Dec 2026: see [Before and after the 8 KB I-cache](#before-and-after-the-8-kb-i-cache)) |
| SRAM size | The SoC's default is 32 KB. The simulation uses the testbench built with 64 KB (`TB_MEM_DEPTH` 16384, as the kernel benchmarks); the depth does not change any access time. CoreMark is linked into 32 KB; for Embench the table says which programs fit 32 KB |
| Compiler | `riscv64-unknown-elf-gcc` 13.2.0 (Ubuntu 13.2.0-11ubuntu1+12), binutils 2.42 |
| Flags | CoreMark: `-O2 -march=rv32imac_zicsr -mabi=ilp32` (and `-O3 -funroll-loops`), one set for every file, linked `-static -nostdlib -nostartfiles -lgcc`. Embench speed: `-O2 -march=rv32imac_zicsr -mabi=ilp32 -ffunction-sections -fdata-sections`, linked `-Wl,-gc-sections`; size: the same with `-Os` and the dummy libraries |
| C library | CoreMark: none (the port supplies `memcpy`/`memset`, which the timed region does not call; `ee_printf` is CoreMark's own). Embench: newlib-nano 4.5.0 `libc_nano.a` and `libm.a`, rv32imc/ilp32 multilib, from the pinned xPack GCC 13.4.0-1 release, because the Ubuntu cross-compiler ships no C library. The Embench reference also used newlib-nano |
| Sources | CoreMark: github.com/eembc/coremark at `1f483d5b`. Embench IoT: github.com/embench/embench-iot tag `embench-1.0` (`0466a18e`). Both are fetched by script into `build/`; nothing from either is copied into this repository (Embench is GPL-3.0) |
| Simulator | Verilator 5.055 (oss-cad-suite), the testbench `tests/isa/tb_isa.v`, 2-state; Icarus gives the same cycle counts ([cpi_breakdown.md](cpi_breakdown.md)) and also runs the CoreMark build |
| Timing | `mcycle` read at the start and end of the timed region. Each region is also bracketed by `BENCH_MARK` instructions, so the testbench counts the same window independently; the two agree to within the few instructions between marker and read (18 cycles for CoreMark, under 50 for Embench) |
| Checking | CoreMark: its own CRCs (list, matrix, state, final) for the performance seeds (0, 0, 0x66) and the validation seeds (0x3415, 0x3415, 0x66). Embench: each program's `verify_benchmark`, reported through `tohost`. Spike lockstep: CoreMark only (below) |

### CoreMark

`tests/coremark/run_coremark.sh [perf|valid]` (`OPT=`, `ITERATIONS=`, `LOCKSTEP=1`, `CPI=1`, `SIM=verilator`).
The port (`core_portme.c/.h`) follows EEMBC's barebones template:

- **time** is `mcycle`, one tick per core clock, and `EE_TICKS_PER_SEC` is 50,000,000, the board clock;
- **output** goes through CoreMark's `ee_printf` to a word in RAM that the testbench prints (`+console=<address>`:
  the low byte of every retired store to that address). CoreMark prints nothing between `start_time()` and
  `stop_time()`, so the output is outside the timed region;
- **exit** is `main` returning to the start-up code, which writes `tohost`;
- **no floating point** (`HAS_FLOAT 0`): CoreMark/MHz is computed from the printed tick count by
  `coremark_report.py` as iterations × 10<sup>6</sup> / ticks.

The run rules ask for at least 10 seconds. A 100-iteration run is 0.79 s at 50 MHz, so CoreMark prints its
"Must execute for at least 10 secs" error and counts it; `coremark_report.py` accepts that one error and no
other, and requires the CRCs to match. Cycles per iteration are nearly constant (390,062 at 100 iterations against
390,342 at 10 and 391,514 for the validation seeds), so the iteration count does not move the result.

**Lockstep with Spike.** Spike's `mcycle` counts instructions, so the stored start time would differ at the first
store. `LOCKSTEP=1` builds a second ELF in which the two clock reads are `addi rd, zero, 0` (same 4-byte length,
`.option norvc`); the script checks that its symbol table is identical to the timed build's, so every address and
every other instruction is the same. That build is compared with Spike instruction by instruction:
**31,347,389 instructions match at `-O2`, 28,088,490 at `-O3 -funroll-loops`** (3 Dec 2026, the build with call
and return prediction; 100 iterations, the whole program including start-up and printing). Before call and return
prediction, 10-iteration runs matched 3,156,537 and 2,828,678; the counts differ from the 2 KB build's by the
length of the printed memory description, which names the cache sizes.

### Embench IoT

`tests/embench/run_embench.sh [speed] [size] [cpi]` fetches Embench, links the repository's board and chip
configurations into its tree (`config/riscv32/boards/brv32p`, `chips/brv32p`, `chips/brv32p-size`) and uses
Embench's own scripts: `build_all.py` to build, `benchmark_speed.py` (with the target module
`run_brv32p.py`) and `benchmark_size.py` to score. `embench_report.py` recomputes the scores from the raw
data and gives the same numbers.

- `start_trigger` and `stop_trigger` (`boardsupport.c`) read `mcycle` and retire markers. After the stop,
  outside the window, `stop_trigger` prints the two values through the console sink.
- `CPU_MHZ` is 1 and `warmup_heat` 1 (one warm-up call before the timed run, Embench's default). Embench
  scales each workload by `CPU_MHZ` and divides the time by it, so with `CPU_MHZ` 1 the time in ms is
  cycles / 1000: the time at 1 MHz. The speed ratio (reference time / this time) is therefore the speed
  per MHz, and **the clock is not needed to compute it**. Embench's reference times are those of the
  Cortex-M4 (STM32F4 Discovery, FPU disabled, GCC 9.2, newlib-nano) normalised the same way, so the reference
  scores 1.0 per MHz (16 at its 16 MHz). At the board's 50 MHz the same runs score 50 × 0.780 = 39.0.
- The size build links Embench's dummy C, maths, GCC and start-up libraries, so only the benchmark and the
  support code are counted, and sums every section whose name starts with `.text`, as `benchmark_size.py` does.

## CoreMark: where the cycles go

From the core's event counters (`+hpm=`, [performance_counters.md](performance_counters.md)) over the timed
region of the 10-iteration runs, per CoreMark iteration. The counters charge every lost cycle to one cause and
sum exactly to cycles minus instructions; the CPI breakdown of the 100-iteration runs (`cpi_breakdown.py`,
`CPI=1`) gives the same split.

| Per iteration | `-O2` | share of lost | `-O3 -funroll-loops` | share of lost |
|---|--:|--:|--:|--:|
| Cycles | 376,533 | | 332,784 | |
| Instructions | 313,226 | | 280,660 | |
| CPI | 1.202 | | 1.186 | |
| Lost cycles | 63,307 | 100% | 52,124 | 100% |
| Load-use | 20,335 | 32.1% | 20,350 | 39.0% |
| Conditional-branch mispredicts (3 each) | 18,051 | 28.5% | 12,414 | 23.8% |
| Multiply-use | 9,396 | 14.8% | 72 | 0.1% |
| Straddle (32-bit instruction across a fetch word) | 8,457 | 13.4% | 5,749 | 11.0% |
| Jumps, calls and returns mispredicted (3 each) | 3,197 | 5.1% | 1,961 | 3.8% |
| D-cache misses and write-buffer waits | 3,634 | 5.7% | 6,523 | 12.5% |
| I-cache misses | 237 | 0.4% | 5,055 | 9.7% |
| Multiply/divide busy, CSR-use, traps | 0 | 0% | 0 | 0% |

With call and return prediction (3 Dec 2026). Before it the same table had 390,344 and 344,286 cycles, 77,118 and
63,626 lost, of which jumps, calls and returns were 19,505 (25.3%) and 14,326 (22.5%), and conditional-branch
mispredicts 15,598 and 11,703: the jumps now share the 64-entry BTB with the taken branches, so 818 more
conditional branches per iteration at `-O2` lose their entry and are mispredicted.

The instruction mix of the `-O2` window (Spike commit log, `insn_mix.py`), per iteration: 58,267 conditional
branches (18.6% of instructions), 54,378 loads (17.4%), 14,436 stores, 9,396 multiplies, no divides, and
6,502 jumps: 1,819 calls, 1,819 returns and 2,864 other jumps. Before call and return prediction the jump count
equalled the testbench's count of jumps redirected in EX (65,017 in 10 iterations): every jump paid. Now 1,066 per
iteration are redirected (10,658 in 10 iterations), one in six.

### What limits it

1. **Load-use: 32% (20,335 per iteration).** A load followed by its use costs one bubble; CoreMark's list and
   state code chase pointers, so the compiler often cannot schedule an independent instruction in between.
   Removing it would give 2.81 CoreMark/MHz. Unrolling does not help (the count is the same at `-O3`).
2. **Control flow: 34% (21,248 per iteration).** Branches resolve in EX, so a redirect costs three bubbles. Jumps,
   calls and returns were a quarter of the lost cycles until the BTB learnt them and a 4-entry return-address stack
   took over the returns (3 Dec 2026, [branch_prediction.md](branch_prediction.md#jumps-calls-and-returns)): their
   cost fell from 19,505 to 3,197 cycles per iteration. What is left is mostly conditional branches (8.9% of them
   mispredicted before jumps shared the BTB, 10.3% now); a 128-entry BTB gives some of that back (measured with the
   2 KB I-cache: +0.9% CoreMark) at 1,175 LUTs and 3,773 flip-flops, and was not taken.
3. **Multiply-use: 15% at `-O2` (9,396 per iteration, one per multiply).** The product is ready after MEM,
   and every one of the 9,396 multiplies in the matrix code is used by the next instruction. `-O3
   -funroll-loops` schedules them apart and the cost falls to 72.

Then come straddles (13%: a 32-bit instruction at an address that is 2 mod 4 needs two fetch words;
`-falign-loops=4`, which the kernel benchmarks use, gave 2.55 instead of 2.53 at `-O2` with the 2 KB I-cache,
not counted in the headline), and the caches (6% at `-O2`, almost all of it the D-cache). At `-O3 -funroll-loops`
the code grows to 24 KB: with the old 2 KB I-cache its misses were 30% of the lost cycles (25,543 per iteration)
and `-O3` gained only through 10% fewer instructions; the 8 KB I-cache holds most of the unrolled code (4,992
per iteration before call and return prediction, 5,055 after), so `-O3` now also has the lower CPI (1.186 against
1.202) and reaches 3.01 CoreMark/MHz (2.91 before call and return prediction; 2.93 with a 16 KB I-cache and no
call and return prediction). With no lost cycles at all CoreMark would be 3.19/MHz at `-O2`: the ceiling for this instruction
count on a single-issue pipeline.

## Embench IoT: per benchmark

Cycles are those of the timed (warm) call. The CPI and the instruction and branch counts are over the same
window (`+stats=`); "JAL/JALR" counts the jumps redirected in EX: the mispredicted ones (until call and return
prediction it was every jump, call and return). Cycles, CPI and the branch counts are with call and return
prediction (3 Dec 2026); code size does not depend on it. "Fits 32 KB" asks for the program's code and data plus 8 KB of stack in the SoC's default SRAM.

| Benchmark | Cycles (timed, warm) | Time at 1 MHz (ms) | Reference (ms) | Speed ratio | Instructions | CPI | Mispredicted branches | JAL/JALR | .text -Os (B) | Size ratio | Fits 32 KB |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|
| aha-mont64 | 4,983,137 | 4,983.1 | 4,004 | 0.80 | 4,531,261 | 1.100 | 87,142 of 458,956 | 4 | 1,146 | 1.07 | yes |
| crc32 | 4,354,485 | 4,354.5 | 4,010 | 0.92 | 4,005,407 | 1.087 | 173 of 174,251 | 4 | 260 | 0.92 | yes |
| cubic | 13,352,604 | 13,352.6 | 3,931 | 0.29 | 7,104,666 | 1.879 | 216,781 of 745,021 | 92,155 | 2,702 | 1.71 | no (36.3 KB + stack) |
| edn | 4,366,599 | 4,366.6 | 4,010 | 0.92 | 3,499,648 | 1.248 | 11,309 of 355,135 | 268 | 1,508 | 1.14 | yes |
| huffbench | 3,471,623 | 3,471.6 | 4,120 | 1.19 | 2,765,719 | 1.255 | 78,984 of 580,504 | 235 | 1,846 | 1.49 | yes |
| matmult-int | 4,354,479 | 4,354.5 | 3,985 | 0.92 | 3,183,120 | 1.368 | 19,462 of 396,567 | 4 | 500 | 1.02 | yes |
| minver | 7,831,207 | 7,831.2 | 3,998 | 0.51 | 4,929,591 | 1.589 | 204,795 of 712,066 | 79,925 | 1,268 | 1.09 | yes |
| nbody | 4,605,598 | 4,605.6 | 2,808 | 0.61 | 3,475,818 | 1.325 | 111,061 of 469,058 | 50,517 | 1,018 | 1.07 | yes |
| nettle-aes | 9,727,883 | 9,727.9 | 4,026 | 0.41 | 4,406,513 | 2.208 | 5,848 of 76,519 | 162 | 2,860 | 1.33 | yes |
| nettle-sha256 | 4,459,452 | 4,459.5 | 3,997 | 0.90 | 4,201,909 | 1.061 | 7,601 of 83,126 | 957 | 5,602 | 1.65 | yes |
| nsichneu | 10,535,166 | 10,535.2 | 4,001 | 0.38 | 2,236,760 | 4.710 | 179,727 of 769,376 | 236,357 | 16,256 | 1.36 | yes |
| picojpeg | 4,940,809 | 4,940.8 | 4,030 | 0.82 | 3,854,289 | 1.282 | 30,102 of 347,137 | 18,318 | 9,254 | 1.33 | yes |
| qrduino | 3,377,295 | 3,377.3 | 4,253 | 1.26 | 2,822,176 | 1.197 | 103,544 of 397,181 | 3,190 | 6,430 | 1.11 | yes |
| sglib-combined | 3,994,510 | 3,994.5 | 3,981 | 1.00 | 2,536,173 | 1.575 | 103,965 of 522,842 | 11,084 | 2,540 | 1.12 | yes |
| slre | 3,582,259 | 3,582.3 | 4,010 | 1.12 | 2,473,062 | 1.449 | 83,050 of 534,711 | 37,405 | 2,612 | 1.19 | yes |
| st | 5,549,513 | 5,549.5 | 4,080 | 0.74 | 3,911,813 | 1.419 | 57,693 of 407,954 | 53,697 | 1,092 | 1.09 | yes |
| statemate | 3,291,769 | 3,291.8 | 4,001 | 1.22 | 2,056,338 | 1.601 | 23,572 of 218,005 | 15,718 | 5,370 | 1.20 | yes |
| ud | 5,198,275 | 5,198.3 | 3,999 | 0.77 | 3,350,681 | 1.551 | 121,199 of 480,351 | 23,654 | 792 | 1.10 | yes |
| wikisort | 2,362,846 | 2,362.8 | 2,779 | 1.18 | 1,545,460 | 1.529 | 21,693 of 183,227 | 17,870 | 4,554 | 1.06 | yes |

- Speed (per MHz, 19 benchmarks): geometric mean 0.780, geometric SD 1.505, range 0.655 (one GSD: 0.518 to 1.173); at the 50 MHz board clock 39.0 (before call and return prediction: 0.752, geometric SD 1.487, 37.6)
- Size (19 benchmarks): geometric mean 1.195, geometric SD 1.174, range 0.386

CPI by cause, measured before call and return prediction (2 Dec 2026), over the same windows (`run_embench.sh cpi`: `cpi_breakdown.py` on each pipeline trace; every
benchmark's cycle count in this second run equals the speed run's). Each cause column is stall cycles per
instruction, so CPI = 1 + the row's columns; "-" is zero.

| benchmark | instrs | cycles | CPI | load-use | mul-use | csr-use | mul/div busy | mispredict | trap/mret/fence.i | I-cache miss | D-cache miss | straddle | other | largest |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|
| aha-mont64 | 4531260 | 5000922 | 1.104 | 0.000 | 0.000 | - | - | 0.062 | - | 0.000 | 0.001 | 0.041 | - | mispredict |
| crc32 | 4005406 | 5399992 | 1.348 | - | - | - | - | 0.261 | - | 0.000 | 0.000 | 0.087 | - | mispredict |
| cubic | 7104665 | 13447019 | 1.893 | 0.006 | 0.006 | - | 0.116 | 0.145 | - | 0.403 | 0.197 | 0.019 | - | I-cache miss |
| edn | 3499647 | 4368188 | 1.248 | 0.002 | 0.068 | - | - | 0.010 | - | 0.000 | 0.080 | 0.088 | - | straddle |
| huffbench | 2765718 | 3615766 | 1.307 | 0.017 | - | - | - | 0.138 | - | 0.000 | 0.107 | 0.045 | - | mispredict |
| matmult-int | 3183119 | 4354787 | 1.368 | 0.003 | 0.116 | - | - | 0.018 | - | 0.000 | 0.226 | 0.005 | - | D-cache miss |
| minver | 4929590 | 8120375 | 1.647 | 0.002 | 0.003 | - | 0.238 | 0.233 | - | 0.000 | 0.136 | 0.035 | - | mul/div busy |
| nbody | 3475817 | 4667203 | 1.343 | 0.004 | 0.004 | - | 0.077 | 0.157 | - | 0.000 | 0.076 | 0.025 | - | mispredict |
| nettle-aes | 4406512 | 9730495 | 2.208 | 0.004 | - | - | 0.061 | 0.005 | - | 0.000 | 1.134 | 0.005 | - | D-cache miss |
| nettle-sha256 | 4201908 | 4478457 | 1.066 | 0.012 | - | - | - | 0.011 | - | 0.000 | 0.038 | 0.005 | - | D-cache miss |
| nsichneu | 2236759 | 10524103 | 4.705 | 0.343 | - | - | - | 0.553 | - | 2.721 | 0.014 | 0.073 | - | I-cache miss |
| picojpeg | 3854288 | 5069444 | 1.315 | 0.007 | 0.006 | - | - | 0.072 | - | 0.001 | 0.201 | 0.028 | - | D-cache miss |
| qrduino | 2822175 | 3437265 | 1.218 | 0.031 | 0.001 | - | - | 0.135 | - | 0.003 | 0.001 | 0.047 | - | mispredict |
| sglib-combined | 2536172 | 4340924 | 1.712 | 0.071 | - | - | 0.113 | 0.274 | - | 0.000 | 0.226 | 0.028 | - | mispredict |
| slre | 2473061 | 3853740 | 1.558 | 0.031 | - | - | - | 0.258 | - | 0.000 | 0.230 | 0.040 | - | mispredict |
| st | 3911812 | 5725256 | 1.464 | 0.005 | 0.004 | - | 0.202 | 0.130 | - | 0.000 | 0.090 | 0.032 | - | mul/div busy |
| statemate | 2056337 | 3333024 | 1.621 | 0.026 | - | - | - | 0.077 | - | 0.000 | 0.497 | 0.021 | - | D-cache miss |
| ud | 3350680 | 5419976 | 1.618 | 0.003 | 0.037 | - | 0.306 | 0.196 | - | 0.000 | 0.037 | 0.039 | - | mul/div busy |
| wikisort | 1545459 | 2531909 | 1.638 | 0.043 | 0.002 | - | 0.206 | 0.187 | - | 0.001 | 0.182 | 0.019 | - | mul/div busy |

### What limits it

Measured before call and return prediction (2 Dec 2026; the update follows the list). Over the 19 timed windows
together, 107.4 million cycles run 66.9 million instructions (CPI 1.61, against
1.25 for CoreMark), and the 40.5 million lost cycles divide as follows (with the 2 KB I-cache: 144.2 million
cycles, CPI 2.16, 77.4 million lost, 55% of them I-cache misses):

| Cause | Lost cycles | Share |
|---|--:|--:|
| D-cache misses and write-buffer waits | 12,520,821 | 30.9% |
| I-cache misses | 8,963,268 | 22.1% |
| Jumps, calls and returns (3 bubbles each) | 5,379,696 | 13.3% |
| Mul/div busy (the 32-step divider) | 4,954,265 | 12.2% |
| Conditional-branch mispredicts (3 each) | 4,051,362 | 10.0% |
| Straddle | 2,322,238 | 5.7% |
| Load-use | 1,485,945 | 3.7% |
| Multiply-use | 847,199 | 2.1% |

(Sums of the per-benchmark CPI columns times the instruction counts; the jump and branch split is from the
testbench's `+stats=` counts times three.)

1. **The D-side: 31%.** With most of the instruction side solved, the data cache is the largest cause.
   `nettle-aes` loses 94% of its lost cycles there (its 9.7 KB of tables against a 2 KB data cache),
   `statemate` 80%, `picojpeg` 64%, `matmult-int` 61% and `nettle-sha256` 58%. The write-through cache also makes
   a store wait when the write buffer is full. A 4 KB data cache was measured with the 8 KB I-cache (0.777 per
   MHz; `nettle-aes` 1.48 times faster, [cache_sweeps.md](cache_sweeps.md)) but is not the default yet.
2. **The I-cache: 22%, almost all of it in two programs.** `nsichneu` (a 17.8 KB function of straight-line code
   that runs through once per pass) spends 58% of its cycles waiting on instruction fetch (70% with 2 KB), and
   `cubic` 21% (the soft-float routines of libgcc and newlib's maths library, spread over more than 8 KB; 45% with
   2 KB). Every other benchmark's hot code now fits. A 16 KB I-cache takes `nsichneu` to 25% and the score to
   0.783, but was not taken for the board's timing margin ([cache_sweeps.md](cache_sweeps.md)). As an arithmetic
   bound, not a measurement: with every I-cache stall removed from these runs the score would be 0.80 per MHz,
   and with the D-cache stalls removed as well 0.91.
3. **Control flow: 23% (13.3% jumps, calls and returns; 10.0% mispredicted branches).** It is the largest cause
   in the programs whose code and data fit the caches (`crc32` 75% of its lost cycles, `qrduino` 62%,
   `aha-mont64` 60%, `slre` 46%, `nbody` 46%, `huffbench` 45%), as in CoreMark. `crc32` makes 348,505 jumps,
   calls and returns in its timed call.
4. **The divider: 12%.** It takes 32 steps per divide, and matters in `ud` (50% of its lost cycles), `st` (44%)
   and the soft-float division routines of `minver` (37%) and `wikisort` (32%).

**With call and return prediction** (3 Dec 2026) the 19 timed calls take 104.3 million cycles (2.9% fewer). The
mispredicted jumps, calls and returns fall from 1,793,232 to 641,524 (5.38 to 1.92 million cycles); the
conditional-branch mispredicts rise from 1,350,454 to 1,467,701 (4.05 to 4.40 million cycles) because jumps now
share the BTB; the other causes are as above. Control flow is therefore 6.3 million cycles instead of 9.4 million.

The float-heavy benchmarks (`cubic` 0.29, `minver` 0.51, `nbody` 0.61, `st` 0.74) are still the lowest
scores, and they are where the reference is strongest: the Cortex-M4 runs the same soft-float code with its FPU
disabled, at 16 MHz from flash with no wait states.

## Before and after the 8 KB I-cache

The first run of these benchmarks (with the 2 KB I-cache that was then the default) found the instruction cache
to be 55% of Embench's lost cycles. The size was then swept (2, 4, 8 and 16 KB, the D-cache at 2 KB) on Embench,
CoreMark, the DSP kernels and ML-KEM-512, and 8 KB became the default (2 Dec 2026): the largest size whose board
builds keep +0.5 ns of setup slack at 50 MHz. The sweep, the cost in the FPGA and the reasons are in
[cache_sweeps.md](cache_sweeps.md#choosing-the-default-i-cache-size-from-embench-and-coremark-2-dec-2026-8-kb).
The figures in this section are for the 8 KB build before call and return prediction (next section). Simulation,
the same programs and tools:

| | 2 KB I-cache | **8 KB I-cache (default)** | 16 KB I-cache (not taken) |
|---|--:|--:|--:|
| Embench IoT speed, per MHz (geometric SD) | 0.589 (1.685) | **0.752 (1.487)** | 0.783 (1.407) |
| Embench, the 19 timed calls together (cycles) | 144,243,747 | **107,418,423** | 100,717,592 |
| Embench size | 1.195 | **1.195** (code size does not depend on the cache) | 1.195 |
| CoreMark/MHz, `-O2` (cycles per iteration) | 2.535 (394,453) | **2.564 (390,062)** | 2.564 (390,062) |
| CoreMark/MHz, `-O3 -funroll-loops` | 2.735 (365,654) | **2.909 (343,784)** | 2.934 (340,873) |
| Benchmarks slower than with 2 KB | | **none** | none |

The largest gains at 8 KB are where the 2 KB cache missed most: `nettle-sha256` 3.3 times faster, `nbody` 1.8,
`statemate` 1.8, `wikisort` 1.6, `cubic` 1.5, `st` 1.5, `minver` 1.4, `nsichneu` 1.4. The FPGA cost is 935 LUTs,
589 flip-flops and one block-RAM tile (Vivado tool estimates).

## Before and after call and return prediction

Until 3 Dec 2026 JAL and JALR never trained the branch predictor, so every jump, call and return cost three
bubbles: a quarter of CoreMark's lost cycles. The BTB now learns jumps (JAL always, other JALR as their last target)
and a 4-entry return-address stack predicts returns, following the RISC-V hint table; the design, its checks and
the measurements that chose the stack depth, the JALR handling and the BTB size are in
[branch_prediction.md](branch_prediction.md#jumps-calls-and-returns). Simulation, 8 KB I-cache, the same binaries
(the instruction counts are identical):

| | Before | **After** |
|---|--:|--:|
| CoreMark/MHz, `-O2` (cycles per iteration) | 2.564 (390,062) | **2.658 (376,253)** |
| CoreMark/MHz, `-O3 -funroll-loops` | 2.909 (343,784) | **3.009 (332,283)** |
| CoreMark mispredicted jumps per iteration, `-O2` | 6,501 | **1,066** |
| CoreMark mispredicted conditional branches per iteration, `-O2` | 5,199 | 6,017 |
| Embench IoT speed, per MHz (geometric SD) | 0.752 (1.487) | **0.780 (1.505)** |
| Embench, the 19 timed calls together (cycles) | 107,418,423 | **104,339,509** |
| Benchmarks slower | | `nsichneu` +0.1% (its jumps miss the 64-entry BTB either way), no other |

Per Embench benchmark, the timed cycles and the mispredicted jumps: `crc32` -19.4% (348,505 jumps to 4),
`sglib-combined` -8.0% (127,518 to 11,084), `slre` -7.0% (129,695 to 37,405), `wikisort` -6.7% (78,484 to 17,870),
`ud` -4.1%, `huffbench` -4.0%, `minver` -3.6%, `st` -3.1%, `picojpeg` -2.5%, `qrduino` -1.7%, `nbody` -1.3%,
`statemate` -1.2%, `cubic` -0.7%, `aha-mont64` and `nettle-sha256` -0.4%, `edn`, `matmult-int` and
`nettle-aes` 0.0%, `nsichneu` +0.1%. The FPGA cost is 116 LUTs and 412 flip-flops; the board builds keep +0.910 ns
(board top) and +0.695 ns (soak) of setup slack at 50 MHz (Vivado tool estimates).

## Before and after the B extension

On 3 Dec 2026 the core gained the ratified B extension (Zba, Zbb, Zbs: [b_extension.md](b_extension.md)). The compiler uses it
when it is told the extension is there, so the programs are rebuilt: the same sources and flags with `-march=..._zba_zbb_zbs`
added (`MARCH=` in `tests/coremark/run_coremark.sh`, `CHIP=brv32p-b` in `tests/embench/run_embench.sh`). Simulation, 8 KB I-cache, the "before" runs on `main`
(`a169590`) with the default build and the "after" runs on this change with the B build; the "before" figures reproduce the ones above exactly.

| | Before (RV32IMAC build) | **With B** | Change |
|---|--:|--:|--:|
| CoreMark/MHz, `-O2` (cycles per iteration) | 2.658 (376,253) | **2.738 (365,268)** | +3.0% |
| CoreMark/MHz, `-O3 -funroll-loops` | 3.009 (332,283) | **3.132 (319,265)** | +4.1% |
| CoreMark validation run, `-O2`; `-O3 -funroll-loops` | 2.649; 3.002 | 2.724; 3.126 | +2.8%; +4.1% |
| CoreMark instructions in the timed region, `-O2` | 31,323,089 | 30,375,311 | -3.0% |
| CoreMark conditional branches mispredicted, `-O2` | 601,728 of 5,826,855 | 555,680 of 5,826,855 | -7.7% |
| CoreMark jumps redirected in EX, `-O2` | 106,486 | 88,726 | -16.7% |
| CoreMark `.text`, `-O2` | 8,728 bytes | 8,582 | -1.7% |
| Embench IoT speed, per MHz (geometric SD) | 0.780 (1.505) | **0.809 (1.526)** | +3.7% |
| Embench, the 19 timed calls together (cycles) | 104,339,509 | 101,051,840 | -3.2% |

The CoreMark validation builds match Spike instruction by instruction with the B extension enabled on both sides (30,509,391 instructions at `-O2`,
27,111,838 at `-O3 -funroll-loops`), and the CRCs check. With B the compiler emits 112 B instructions in CoreMark's `-O2` code (45 `zext.h`, 29 `sh2add`,
20 `sext.h`, 11 `sh1add`, 3 `max`, 2 `bexti`, 1 `sh3add`, 1 `bset`), which is about 3% fewer instructions at the same CPI. The mispredict and jump counts fall as well
because the compiler's code for the branchy functions changed with the available instructions (it is not the predictor: the predictor is the same
RTL); the conditional branches are the same 5,826,855. Per Embench benchmark (timed cycles, simulation):

| Benchmark | Cycles before | Cycles with B | Cycles | Instructions | Speed before | Speed with B |
|---|--:|--:|--:|--:|--:|--:|
| aha-mont64 | 4,983,137 | 4,983,137 | +0.0% | +0.0% | 0.80 | 0.80 |
| crc32 | 4,354,485 | 3,657,998 | -16.0% | -8.7% | 0.92 | 1.10 |
| cubic | 13,352,604 | 13,413,002 | +0.5% | -0.0% | 0.29 | 0.29 |
| edn | 4,366,599 | 4,317,338 | -1.1% | -1.1% | 0.92 | 0.93 |
| huffbench | 3,471,623 | 3,330,615 | -4.1% | -8.2% | 1.19 | 1.24 |
| matmult-int | 4,354,479 | 4,354,547 | +0.0% | -0.0% | 0.92 | 0.92 |
| minver | 7,831,207 | 7,735,763 | -1.2% | -0.8% | 0.51 | 0.52 |
| nbody | 4,605,598 | 4,662,730 | +1.2% | +0.0% | 0.61 | 0.60 |
| nettle-aes | 9,727,883 | 8,826,702 | -9.3% | -19.3% | 0.41 | 0.46 |
| nettle-sha256 | 4,459,452 | 3,319,932 | -25.6% | -27.4% | 0.90 | 1.20 |
| nsichneu | 10,535,166 | 10,535,166 | +0.0% | +0.0% | 0.38 | 0.38 |
| picojpeg | 4,940,809 | 4,819,257 | -2.5% | -5.1% | 0.82 | 0.84 |
| qrduino | 3,377,295 | 3,203,507 | -5.1% | -4.8% | 1.26 | 1.33 |
| sglib-combined | 3,994,510 | 3,879,347 | -2.9% | -5.8% | 1.00 | 1.03 |
| slre | 3,582,259 | 3,576,543 | -0.2% | -0.1% | 1.12 | 1.12 |
| st | 5,549,513 | 5,522,754 | -0.5% | -0.1% | 0.74 | 0.74 |
| statemate | 3,291,769 | 3,291,769 | +0.0% | +0.0% | 1.22 | 1.22 |
| ud | 5,198,275 | 5,195,319 | -0.1% | -0.1% | 0.77 | 0.77 |
| wikisort | 2,362,846 | 2,426,414 | +2.7% | -0.2% | 1.18 | 1.15 |

`nettle-sha256` (rotates and `andn`), `crc32`, `nettle-aes` and `huffbench` gain most; `wikisort` takes 2.7% and `nbody` 1.2% more cycles with the same or fewer instructions,
a code-layout effect of the rebuilt program (instruction-cache and straddle cycles), not of the extension. The FPGA cost is about 400 LUTs (388 against a re-run of main in the same session, 410 against the earlier figure) and 12 to 59 flip-flops
out of context; the board builds have +1.540 ns (board top) and +0.672 ns (soak) of setup slack at 50 MHz (Vivado tool estimates; [b_extension.md](b_extension.md#5-cost-and-measurements)).
The headline figures at the top of this page, and the comparison with other cores below, stay those of the default RV32IMAC build,
the one the other cores' published figures are for.

## Before and after Zcb and Zicond

Zcb (the 16-bit forms of byte and halfword loads and stores, zero and sign extensions, `not` and `mul`) and Zicond ([zcb_zicond.md](zcb_zicond.md)) were added on top of the B extension on 3 Dec 2026. The programs are rebuilt with `_zcb_zicond` added to the B build's `-march`
(`MARCH=` in `tests/coremark/run_coremark.sh`, `CHIP=brv32p-bz` in `tests/embench/run_embench.sh`); the "before" is the B build of the section above, which gives the same cycles on the new RTL. Simulation, 8 KB I-cache.

| | B build | **With Zcb and Zicond** | Change |
|---|--:|--:|--:|
| CoreMark/MHz, `-O2` (cycles per iteration) | 2.738 (365,268) | **2.764 (361,765)** | +1.0% |
| CoreMark/MHz, `-O3 -funroll-loops` | 3.132 (319,265) | **3.090 (323,653)** | -1.4% |
| CoreMark validation run, `-O2`; `-O3 -funroll-loops` | 2.724; 3.126 | 2.751; 3.083 | +1.0%; -1.4% |
| CoreMark instructions in the timed region, `-O2` | 30,375,311 | 30,375,311 | 0 |
| CoreMark conditional branches mispredicted, `-O2`; `-O3 -funroll-loops` | 555,680; 386,453 | 569,505; 520,644 | +2.5%; +34.7% |
| CoreMark `.text`, `-O2`; `-O3 -funroll-loops` | 8,582; 22,778 bytes | 8,298; 22,510 | -3.3%; -1.2% |
| Embench IoT speed, per MHz (geometric SD) | 0.809 (1.526) | **0.814 (1.528)** | +0.6% |
| Embench, the 19 timed calls together (cycles) | 101,051,840 | 100,492,439 | -0.6% |

The CoreMark validation builds match Spike with Zcb and Zicond enabled on both sides (30,509,589 instructions at `-O2`, 27,111,974 at `-O3 -funroll-loops`), and the CRCs check. The compiler emits 140 Zcb instructions in CoreMark's `-O2` code (34 `c.lbu`, 28 `c.lh`, 25 `c.zext.b`, 23 `c.zext.h`, 9 `c.sext.h`,
8 `c.mul`, 7 `c.sh`, 3 `c.lhu`, 2 `c.sb`, 1 `c.not`) and no `czero.eqz` or `czero.nez` (GCC 13.2 does not generate Zicond). Zcb removes no instruction: it makes 140 of them 2 bytes instead of 4, so the speed change is code layout, and it goes both ways (`-O2` faster, `-O3 -funroll-loops` slower with
the same instruction count and 134,000 more conditional branches mispredicted per 100 iterations). Per Embench benchmark (timed cycles, simulation; instruction counts are unchanged in all 19):

| Benchmark | Cycles B build | Cycles with Zcb, Zicond | Cycles | Speed B build | Speed with Zcb, Zicond |
|---|--:|--:|--:|--:|--:|
| aha-mont64 | 4,983,137 | 4,951,411 | -0.6% | 0.80 | 0.81 |
| crc32 | 3,657,998 | 3,832,066 | +4.8% | 1.10 | 1.05 |
| cubic | 13,413,002 | 13,353,900 | -0.4% | 0.29 | 0.29 |
| edn | 4,317,338 | 4,022,157 | -6.8% | 0.93 | 1.00 |
| huffbench | 3,330,615 | 3,303,719 | -0.8% | 1.24 | 1.25 |
| matmult-int | 4,354,547 | 4,336,052 | -0.4% | 0.92 | 0.92 |
| minver | 7,735,763 | 7,754,111 | +0.2% | 0.52 | 0.52 |
| nbody | 4,662,730 | 4,596,927 | -1.4% | 0.60 | 0.61 |
| nettle-aes | 8,826,702 | 8,821,365 | -0.1% | 0.46 | 0.46 |
| nettle-sha256 | 3,319,932 | 3,266,272 | -1.6% | 1.20 | 1.22 |
| nsichneu | 10,535,166 | 10,535,163 | -0.0% | 0.38 | 0.38 |
| picojpeg | 4,819,257 | 4,719,379 | -2.1% | 0.84 | 0.85 |
| qrduino | 3,203,507 | 3,172,096 | -1.0% | 1.33 | 1.34 |
| sglib-combined | 3,879,347 | 3,822,316 | -1.5% | 1.03 | 1.04 |
| slre | 3,576,543 | 3,534,090 | -1.2% | 1.12 | 1.13 |
| st | 5,522,754 | 5,522,455 | -0.0% | 0.74 | 0.74 |
| statemate | 3,291,769 | 3,319,242 | +0.8% | 1.22 | 1.21 |
| ud | 5,195,319 | 5,207,133 | +0.2% | 0.77 | 0.77 |
| wikisort | 2,426,414 | 2,422,585 | -0.2% | 1.15 | 1.15 |

`edn` gains 6.8% and `crc32` takes 4.8% more cycles with no change in instructions; the rest are within 2%. Zcb is a code-size feature (CoreMark `.text` -3.3% at `-O2`) with a small, layout-dependent effect on speed; it costs 310 LUTs out of context (a tool estimate), and the soak board build has +0.263 ns of setup slack,
below the +0.5 ns of REQ-FPGA-5 (one run; [zcb_zicond.md](zcb_zicond.md#4-cost-and-measurements)).

## Comparison with other cores

Published figures, from each core's own documentation; the conditions behind them (compiler, flags, memory) differ
from these and from each other, so the table places BRV32P, it does not rank it. Only figures that could be read
on the core's own published page are listed.

| Core | Organisation | CoreMark/MHz | Source |
|---|---|--:|---|
| **BRV32P** (this page, simulation) | 5-stage in-order RV32IMAC, 8 KB I-cache + 2 KB D-cache, call and return prediction | **2.66** (`-O2`), 3.01 (`-O3 -funroll-loops`) | this document |
| VexRiscv, full, no cache | 5-stage RV32IM | 2.30 | VexRiscv README, https://github.com/SpinalHDL/VexRiscv |
| VexRiscv, full max perf, 8 KB caches | 5-stage RV32IM | 2.57 | VexRiscv README, https://github.com/SpinalHDL/VexRiscv |
| NEORV32 (rv32imc_Zicsr_Zicntr) | mostly 2-stage | 0.95 (flags not stated) | NEORV32 README, https://github.com/stnolting/neorv32 |

No published Embench IoT 1.0 scores were found for these cores, so Embench is compared only with its own
reference, the Cortex-M4 (1.0 per MHz by construction).

## CoreMark on the board

EEMBC's run rules ask for a run of at least 10 seconds, so the board runs 2,000 iterations (about 14.7 s at
50 MHz), where the simulations run 100. `fpga/coremark/build.sh` builds the same sources and port as the
simulation (`tests/coremark/core_portme.c`, with `-DBRV32P_BOARD` so the characters go to the UART instead of the
testbench's sink) for the board's 128 KB SRAM, and `fpga/coremark/run_board.sh` loads the bitstream into the
FPGA's configuration SRAM over JTAG (never the flash) and keeps the UART output. Each program was built into its
own bitstream by `scripts/vivado_board.tcl` from main at f4979bd (setup slack +1.238 ns at 50 MHz in each, a
tool estimate). The logs are in `fpga/coremark/logs/`.

| Run (B extension, `-march=rv32imac_zicsr_zba_zbb_zbs`) | Ticks (`mcycle`, 50 MHz) | Time | CoreMark/MHz | Result |
|---|---|---|---|---|
| Performance, `-O2` | 733,268,848 | 14.7 s | **2.73** | Correct operation validated |
| Validation, `-O2` | 737,043,378 | 14.7 s | 2.71 | Correct operation validated (`crcfinal` 0x0cac, EEMBC's 2K validation value) |
| Performance, `-O3 -funroll-loops` | 641,608,655 | 12.8 s | **3.12** | Correct operation validated |

CoreMark/MHz is iterations × 10^6 / ticks. Both targets of REQ-PERF-1 hold on the board: at least 2.5 for the
default build and 3.0 for the fastest. The board figures are a little below the simulation's 2.74 and 3.13 because
the program differs: the board link script (128 KB, the stack at 0x8002_0000) moves code and data, and 2,000
iterations is not 100; the simulation of the board's own program gives the board's number (below).

### Simulation and the board

The core is deterministic: the SRAM, the fabric and the caches are on the core clock and modelled cycle for
cycle, so the same program from the same reset state should take the same cycles on the board as in the
simulation. That was checked on the `-O2` performance program:

- The simulation of the board's image (Verilator, 128 KB SRAM, 78 minutes) retires the start and stop markers
  733,220,643 cycles apart. For this program the markers sit 30 cycles outside the two `mcycle` reads (read
  from the trace of a 10-iteration run of the same code: `ITERATIONS` only changes a data word), so the simulation
  predicts **733,220,613** ticks.
- The board, built with the testbench's reset address (`RESET_PC` = 0x8000_0000), printed **733,220,613**. Equal.
- The default board build starts at 0x0000_0000, the SRAM's alias, and printed 733,268,848: 48,235 cycles more
  (0.0066%, about 24 a iteration). The program and the RTL are the same, so the difference comes from the
  addresses the code runs at; the testbench always starts at 0x8000_0000 and does not model it. Narrowed in simulation (a testbench
  started at 0x0, the 10-iteration build of the same code): the timed region retires the same 3,037,493 instructions
  and resolves the same 582,665 branches at either address, but from 0x0 it has 38 more conditional-branch
  mispredictions and 38 more jumps redirected in EX, and 475 more cycles. So the program's path is the same and the
  branch prediction differs; the predictor indexes on low PC bits and compares full-address tags, so which of its
  inputs depends on the high address bits is still open.

Embench has not been run on the board.

## What was not done

- Embench is not run on the board; only CoreMark is (above).
- Each CoreMark program here was built into its own bitstream, because the `updatemem` swap did not work; it is now
  replaced by `board/swap_program.tcl` ([board_bringup.md](board_bringup.md)), which gives the same ticks.
- Embench is not compared with Spike instruction by instruction (each program retires 4 to 15 million
  instructions in the timed call alone); correctness rests on Embench's own result checks, all 19 of which pass.
  The CoreMark lockstep exercises the same flow, compiler and core.
- `cubic` does not fit the SoC's default 32 KB SRAM (36.3 KB of code and data, most of it newlib's maths
  library); it was run in the 64 KB testbench like the rest.
- The newlib-nano libraries are the rv32imc build (no rv32imac multilib in the xPack release); they contain no
  atomics, so the code is what an rv32imac build would be apart from the compiler version (13.4.0 for the
  library against 13.2.0 for the benchmarks).
