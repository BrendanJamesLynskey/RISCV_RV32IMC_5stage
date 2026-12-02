# Industry-standard benchmarks: CoreMark and Embench IoT

BRV32P's own kernels ([cpi_breakdown.md](cpi_breakdown.md)) show what the extensions buy; they cannot be
compared with another core. CoreMark and Embench IoT can: both are run by other projects under published rules,
both report a figure per MHz, and Embench also reports code size. This page gives the method, the results, and
where the lost cycles go.

**Every figure on this page is from RTL simulation** (Verilator, cycle-exact for the RTL). None has been
measured on the board yet; see [Simulation and the board](#simulation-and-the-board).

## Results

| Benchmark | Result | Conditions |
|---|---|---|
| CoreMark 1.0 | **2.53 CoreMark/MHz** (`-O2`) | 2K performance run, 100 iterations, 394,453 cycles per iteration; validation run passes |
| CoreMark 1.0 | 2.73 CoreMark/MHz (`-O3 -funroll-loops`) | 365,654 cycles per iteration; validation run passes |
| Embench IoT 1.0, speed | **0.59 per MHz** (geometric SD 1.69; one-SD range 0.35 to 0.99) | 19 of 19 benchmarks, `-O2`, relative to Embench's Cortex-M4 reference; 29.4 at the 50 MHz board clock |
| Embench IoT 1.0, size | **1.20** (geometric SD 1.17) | 19 of 19, `-Os` with Embench's dummy libraries, `.text` relative to the reference (smaller is better) |

In the EEMBC reporting form (simulation):

    CoreMark/MHz 1.0 : 2.53 / GCC 13.2.0 -O2 -march=rv32imac_zicsr -mabi=ilp32 / Stack, on-chip SRAM 1:1, 2 KB 2-way I- and D-caches 1:1
    CoreMark/MHz 1.0 : 2.73 / GCC 13.2.0 -O3 -funroll-loops -march=rv32imac_zicsr -mabi=ilp32 / Stack, on-chip SRAM 1:1, 2 KB 2-way I- and D-caches 1:1

The CoreMark figure clears the 2.5 bar the requirements research proposed (from VexRiscv at 2.30 to 2.57 and the
Cortex-M0 at 2.25 to 2.33), and falls short of the 3.0 stretch figure and of the Cortex-M3/M4 at 3.3 to 3.4. The
Embench figure is lower than CoreMark suggests, for two reasons found below: the soft-float benchmarks, and the
2 KB instruction cache on the programs with large straight-line code.

## Method and conditions

| Item | Setting |
|---|---|
| Core | BRV32P default build of this branch: 5-stage in-order RV32IMAC (Zicsr, Zicntr, Zihpm); the DSP and crypto extensions are present but no benchmark uses them |
| Clock and memory | One clock: on-chip SRAM (block RAM on the board) behind the AXI4-Lite fabric, 1:1 with the core; 2 KB two-way instruction cache and 2 KB two-way write-through data cache, 16-byte lines, both on |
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
other, and requires the CRCs to match. Cycles per iteration are constant (394,453 at 100 iterations against
394,598 at 10 and 395,921 for the validation seeds), so the iteration count does not move the result.

**Lockstep with Spike.** Spike's `mcycle` counts instructions, so the stored start time would differ at the first
store. `LOCKSTEP=1` builds a second ELF in which the two clock reads are `addi rd, zero, 0` (same 4-byte length,
`.option norvc`); the script checks that its symbol table is identical to the timed build's, so every address and
every other instruction is the same. That build is compared with Spike instruction by instruction:
**3,156,321 instructions match at `-O2`, 2,828,525 at `-O3 -funroll-loops`** (10 iterations, the whole program
including start-up and printing).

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
  scores 1.0 per MHz (16 at its 16 MHz). At the board's 50 MHz the same runs score 50 × 0.589 = 29.4.
- The size build links Embench's dummy C, maths, GCC and start-up libraries, so only the benchmark and the
  support code are counted, and sums every section whose name starts with `.text`, as `benchmark_size.py` does.

## CoreMark: where the cycles go

From the core's event counters (`+hpm=`, [performance_counters.md](performance_counters.md)) over the timed
region of the 10-iteration runs, per CoreMark iteration. The counters charge every lost cycle to one cause and
sum exactly to cycles minus instructions; the CPI breakdown of the 100-iteration runs (`cpi_breakdown.py`,
`CPI=1`) gives the same split.

| Per iteration | `-O2` | share of lost | `-O3 -funroll-loops` | share of lost |
|---|--:|--:|--:|--:|
| Cycles | 394,599 | | 365,863 | |
| Instructions | 313,226 | | 280,660 | |
| CPI | 1.260 | | 1.304 | |
| Lost cycles | 81,373 | 100% | 85,203 | 100% |
| Jumps, calls and returns (3 bubbles each) | 19,505 | 24.0% | 14,326 | 16.8% |
| Load-use | 20,335 | 25.0% | 20,350 | 23.9% |
| Conditional-branch mispredicts (3 each) | 15,598 | 19.2% | 11,703 | 13.7% |
| Multiply-use | 9,396 | 11.5% | 72 | 0.1% |
| Straddle (32-bit instruction across a fetch word) | 8,457 | 10.4% | 5,750 | 6.7% |
| I-cache misses | 4,246 | 5.2% | 25,543 | 30.0% |
| D-cache misses and write-buffer waits | 3,836 | 4.7% | 7,459 | 8.8% |
| Multiply/divide busy, CSR-use, traps | 0 | 0% | 0 | 0% |

The instruction mix of the `-O2` window (Spike commit log, `insn_mix.py`), per iteration: 58,267 conditional
branches (18.6% of instructions), 54,378 loads (17.4%), 14,436 stores, 9,396 multiplies, no divides, and
6,502 jumps: 1,819 calls, 1,819 returns and 2,864 other jumps. The jump count equals the testbench's count of
jumps redirected in EX (65,017 in 10 iterations), which confirms that every jump pays.

### What limits it

1. **Control flow: 43% of the lost cycles at `-O2` (35,103 per iteration).** Branches resolve in EX, so a
   redirect costs three bubbles. The predictor learns only conditional branches; `JAL` and `JALR` never train
   it (`brv32p_core.v`), so every call, every return and every unconditional jump costs three bubbles:
   19,505 cycles per iteration, more than the 15,598 lost to the 8.9% of conditional branches that are
   mispredicted. Removing the jump cost alone would give 2.67 CoreMark/MHz at `-O2`. That needs a BTB that
   also holds `JAL` targets and a return-address stack, or a decode-stage redirect for `JAL` (one bubble
   instead of three, no table). [branch_prediction.md](branch_prediction.md) measures five predictors on
   conditional branches only.
2. **Load-use: 25% (20,335 per iteration).** A load followed by its use costs one bubble; CoreMark's list and
   state code chase pointers, so the compiler often cannot schedule an independent instruction in between.
   Removing it would give 2.67 CoreMark/MHz. Unrolling does not help (the count is the same at `-O3`).
3. **Multiply-use: 11.5% at `-O2` (9,396 per iteration, one per multiply).** The product is ready after MEM,
   and every one of the 9,396 multiplies in the matrix code is used by the next instruction. `-O3
   -funroll-loops` schedules them apart and the cost falls to 72.

Then come straddles (10.4%: a 32-bit instruction at an address that is 2 mod 4 needs two fetch words;
`-falign-loops=4`, which the kernel benchmarks use, gives 2.55 instead of 2.53 at `-O2`, not counted in the
headline), and the caches (10% at `-O2`). At `-O3 -funroll-loops` the code grows to 24 KB, and the I-cache
becomes the largest single cause (30%); the higher CoreMark/MHz comes from 10% fewer instructions, not from a
lower CPI. With no lost cycles at all CoreMark would be 3.19/MHz at `-O2`: the ceiling for this instruction
count on a single-issue pipeline.

## Embench IoT: per benchmark

Cycles are those of the timed (warm) call. The CPI and the instruction and branch counts are over the same
window (`+stats=`); "JAL/JALR" counts the jumps redirected in EX, which on this core is every jump, call and
return. "Fits 32 KB" asks for the program's code and data plus 8 KB of stack in the SoC's default SRAM.

| Benchmark | Cycles (timed, warm) | Time at 1 MHz (ms) | Reference (ms) | Speed ratio | Instructions | CPI | Mispredicted branches | JAL/JALR | .text -Os (B) | Size ratio | Fits 32 KB |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|
| aha-mont64 | 5,000,903 | 5,000.9 | 4,004 | 0.80 | 4,531,261 | 1.104 | 87,141 of 458,956 | 5,927 | 1,146 | 1.07 | yes |
| crc32 | 5,399,988 | 5,400.0 | 4,010 | 0.74 | 4,005,407 | 1.348 | 173 of 174,251 | 348,505 | 260 | 0.92 | yes |
| cubic | 20,154,156 | 20,154.2 | 3,931 | 0.20 | 7,104,666 | 2.837 | 198,039 of 745,021 | 145,665 | 2,702 | 1.71 | no (36.3 KB + stack) |
| edn | 4,368,156 | 4,368.2 | 4,010 | 0.92 | 3,499,648 | 1.248 | 11,308 of 355,135 | 788 | 1,508 | 1.14 | yes |
| huffbench | 3,617,747 | 3,617.7 | 4,120 | 1.14 | 2,765,719 | 1.308 | 78,961 of 580,504 | 48,295 | 1,846 | 1.49 | yes |
| matmult-int | 4,354,755 | 4,354.8 | 3,985 | 0.92 | 3,183,120 | 1.368 | 19,461 of 396,567 | 97 | 500 | 1.02 | yes |
| minver | 11,072,767 | 11,072.8 | 3,998 | 0.36 | 4,929,591 | 2.246 | 176,488 of 712,066 | 205,910 | 1,268 | 1.09 | yes |
| nbody | 8,480,763 | 8,480.8 | 2,808 | 0.33 | 3,475,818 | 2.440 | 97,342 of 469,058 | 84,162 | 1,018 | 1.07 | yes |
| nettle-aes | 9,869,886 | 9,869.9 | 4,026 | 0.41 | 4,406,513 | 2.240 | 5,848 of 76,519 | 1,019 | 2,860 | 1.33 | yes |
| nettle-sha256 | 14,621,729 | 14,621.7 | 3,997 | 0.27 | 4,201,909 | 3.480 | 7,124 of 83,126 | 8,080 | 5,602 | 1.65 | yes |
| nsichneu | 14,636,751 | 14,636.8 | 4,001 | 0.27 | 2,236,760 | 6.544 | 176,033 of 769,376 | 236,357 | 16,256 | 1.36 | yes |
| picojpeg | 5,991,652 | 5,991.7 | 4,030 | 0.67 | 3,854,289 | 1.555 | 25,918 of 347,137 | 66,341 | 9,254 | 1.33 | yes |
| qrduino | 3,468,283 | 3,468.3 | 4,253 | 1.23 | 2,822,176 | 1.229 | 101,499 of 397,181 | 25,170 | 6,430 | 1.11 | yes |
| sglib-combined | 4,365,861 | 4,365.9 | 3,981 | 0.91 | 2,536,173 | 1.721 | 104,110 of 522,842 | 127,518 | 2,540 | 1.12 | yes |
| slre | 4,092,267 | 4,092.3 | 4,010 | 0.98 | 2,473,062 | 1.655 | 82,719 of 534,711 | 129,695 | 2,612 | 1.19 | yes |
| st | 8,496,171 | 8,496.2 | 4,080 | 0.48 | 3,911,813 | 2.172 | 40,832 of 407,954 | 129,095 | 1,092 | 1.09 | yes |
| statemate | 5,852,991 | 5,853.0 | 4,001 | 0.68 | 2,056,338 | 2.846 | 17,679 of 218,005 | 35,357 | 5,370 | 1.20 | yes |
| ud | 6,368,924 | 6,368.9 | 3,999 | 0.63 | 3,350,681 | 1.901 | 101,985 of 480,351 | 116,767 | 792 | 1.10 | yes |
| wikisort | 4,029,997 | 4,030.0 | 2,779 | 0.69 | 1,545,460 | 2.608 | 17,794 of 183,227 | 78,484 | 4,554 | 1.06 | yes |

- Speed (per MHz, 19 benchmarks): geometric mean 0.589, geometric SD 1.685, range 0.643 (one GSD: 0.349 to 0.992); at the 50 MHz board clock 29.4
- Size (19 benchmarks): geometric mean 1.195, geometric SD 1.174, range 0.386

CPI by cause over the same windows (`run_embench.sh cpi`: `cpi_breakdown.py` on each pipeline trace; every
benchmark's cycle count in this second run equals the speed run's). Each cause column is stall cycles per
instruction, so CPI = 1 + the row's columns; "-" is zero.

| benchmark | instrs | cycles | CPI | load-use | mul-use | csr-use | mul/div busy | mispredict | trap/mret/fence.i | I-cache miss | D-cache miss | straddle | other | largest |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|
| aha-mont64 | 4531260 | 5000922 | 1.104 | 0.000 | 0.000 | - | - | 0.062 | - | 0.000 | 0.001 | 0.041 | - | mispredict |
| crc32 | 4005406 | 5399992 | 1.348 | - | - | - | - | 0.261 | - | 0.000 | 0.000 | 0.087 | - | mispredict |
| cubic | 7104665 | 20154173 | 2.837 | 0.006 | 0.006 | - | 0.114 | 0.145 | - | 1.263 | 0.284 | 0.019 | - | I-cache miss |
| edn | 3499647 | 4368188 | 1.248 | 0.002 | 0.068 | - | - | 0.010 | - | 0.000 | 0.080 | 0.088 | - | straddle |
| huffbench | 2765718 | 3617779 | 1.308 | 0.017 | - | - | - | 0.138 | - | 0.001 | 0.107 | 0.045 | - | mispredict |
| matmult-int | 3183119 | 4354787 | 1.368 | 0.003 | 0.116 | - | - | 0.018 | - | 0.000 | 0.226 | 0.005 | - | D-cache miss |
| minver | 4929590 | 11072786 | 2.246 | 0.002 | 0.003 | - | 0.238 | 0.233 | - | 0.535 | 0.200 | 0.035 | - | I-cache miss |
| nbody | 3475817 | 8480782 | 2.440 | 0.004 | 0.004 | - | 0.073 | 0.157 | - | 1.077 | 0.100 | 0.025 | - | I-cache miss |
| nettle-aes | 4406512 | 9869927 | 2.240 | 0.004 | - | - | 0.061 | 0.005 | - | 0.027 | 1.139 | 0.005 | - | D-cache miss |
| nettle-sha256 | 4201908 | 14621746 | 3.480 | 0.012 | - | - | - | 0.011 | - | 2.292 | 0.161 | 0.005 | - | I-cache miss |
| nsichneu | 2236759 | 14636770 | 6.544 | 0.343 | - | - | - | 0.553 | - | 4.560 | 0.014 | 0.073 | - | I-cache miss |
| picojpeg | 3854288 | 5991656 | 1.555 | 0.007 | 0.006 | - | - | 0.072 | - | 0.216 | 0.225 | 0.028 | - | D-cache miss |
| qrduino | 2822175 | 3468313 | 1.229 | 0.031 | 0.001 | - | - | 0.135 | - | 0.013 | 0.002 | 0.047 | - | mispredict |
| sglib-combined | 2536172 | 4365902 | 1.721 | 0.071 | - | - | 0.113 | 0.274 | - | 0.007 | 0.229 | 0.028 | - | mispredict |
| slre | 2473061 | 4092271 | 1.655 | 0.031 | - | - | - | 0.258 | - | 0.081 | 0.245 | 0.040 | - | mispredict |
| st | 3911812 | 8496212 | 2.172 | 0.005 | 0.004 | - | 0.202 | 0.130 | - | 0.657 | 0.142 | 0.032 | - | I-cache miss |
| statemate | 2056337 | 5853008 | 2.846 | 0.026 | - | - | - | 0.077 | - | 0.756 | 0.966 | 0.021 | - | D-cache miss |
| ud | 3350680 | 6368928 | 1.901 | 0.003 | 0.037 | - | 0.306 | 0.196 | - | 0.283 | 0.037 | 0.039 | - | mul/div busy |
| wikisort | 1545459 | 4030027 | 2.608 | 0.043 | 0.002 | - | 0.206 | 0.187 | - | 0.916 | 0.236 | 0.019 | - | I-cache miss |

### What limits it

Over the 19 timed windows together, 144.2 million cycles run 66.9 million instructions (CPI 2.16, against
1.26 for CoreMark), and the 77.4 million lost cycles divide as follows:

| Cause | Lost cycles | Share |
|---|--:|--:|
| I-cache misses | 42,881,933 | 55.4% |
| D-cache misses and write-buffer waits | 15,468,028 | 20.0% |
| Jumps, calls and returns (3 bubbles each) | 5,379,696 | 7.0% |
| Mul/div busy (the 32-step divider) | 4,926,152 | 6.4% |
| Conditional-branch mispredicts (3 each) | 4,051,362 | 5.2% |
| Straddle | 2,322,238 | 3.0% |
| Load-use | 1,485,945 | 1.9% |
| Multiply-use | 847,199 | 1.1% |

(Sums of the per-benchmark CPI columns times the instruction counts; the jump and branch split is from the
testbench's `+stats=` counts times three.)

1. **The 2 KB instruction cache: 55% of the lost cycles.** Seven benchmarks spend over a quarter of all their
   cycles waiting on instruction fetch: `nsichneu` 70% (a 17.8 KB function of straight-line code that runs
   through once per pass), `nettle-sha256` 66% (an unrolled 5 KB compression function), `cubic` 45% and `nbody` 44% (the
   soft-float routines of libgcc and newlib's maths library, called from the loop and spread over more than
   2 KB), `wikisort` 35%, `st` 30% and `statemate` 27%. CoreMark's hot code fits in 2 KB at `-O2`, which is why
   CoreMark does not show this. As an arithmetic bound, not a measurement: with every I-cache stall removed
   from these same runs the Embench score would be 0.77 per MHz, and with the D-cache stalls removed as well
   0.91. [cache_sweeps.md](cache_sweeps.md) already found ML-KEM's hot code between 2 and 4 KB; Embench says
   the same more strongly, so the I-cache size is the first parameter to revisit for balanced performance.
2. **The D-side: 20%.** `nettle-aes` loses 92% of its lost cycles there (its 9.7 KB of tables against a 2 KB
   data cache), `matmult-int` 61% and `statemate` 52%. The write-through cache also makes a store wait when the write
   buffer is full.
3. **Control flow: 12% (7.0% jumps, calls and returns; 5.2% mispredicted branches).** It is the largest cause
   in the programs whose code fits the caches (`crc32` 75% of its lost cycles, `aha-mont64` 60%, `qrduino`
   59%, `huffbench` 45%), as in CoreMark. `crc32` makes 348,505 jumps, calls and returns in its timed call.

The divider (6.4%) matters in `ud` (34% of its lost cycles) and in the soft-float division routines of
`minver` and `wikisort`; it takes 32 steps per divide. The float-heavy benchmarks (`cubic` 0.20, `nbody` 0.33,
`minver` 0.36, `st` 0.48) are also where the reference is strongest: the Cortex-M4 runs the same soft-float
code with its FPU disabled, and at its 16 MHz the STM32F4's flash needs no wait states, so
the reference pays nothing like the I-cache cost seen here.

## Comparison with other cores

Published figures, from the sources listed; the conditions behind them (compiler, flags, memory) differ from
these and from each other, so the table places BRV32P, it does not rank it. Values marked as WikiChip were
taken from a search snippet of the page, which could not be re-fetched for the research note.

| Core | Organisation | CoreMark/MHz | Source |
|---|---|--:|---|
| **BRV32P** (this page, simulation) | 5-stage in-order RV32IMAC, 2 KB + 2 KB caches | **2.53** (`-O2`), 2.73 (`-O3 -funroll-loops`) | this document |
| Arm Cortex-M0 | 3-stage, ARMv6-M | 2.33 | WikiChip, https://en.wikichip.org/wiki/coremark-mhz |
| Arm Cortex-M3 | 3-stage, ARMv7-M | 3.34 | WikiChip, https://en.wikichip.org/wiki/coremark-mhz |
| Arm Cortex-M4 | 3-stage, ARMv7E-M | 3.42 | WikiChip, https://en.wikichip.org/wiki/coremark-mhz |
| SiFive E31 | 5-stage RV32IMAC | 3.01 | WikiChip, https://en.wikichip.org/wiki/coremark-mhz |
| VexRiscv, full, no cache | 5-stage RV32IM | 2.30 | VexRiscv README, https://github.com/SpinalHDL/VexRiscv |
| VexRiscv, full max perf, 8 KB caches | 5-stage RV32IM | 2.57 | VexRiscv README, https://github.com/SpinalHDL/VexRiscv |
| NEORV32 (rv32imc_Zicsr_Zicntr) | mostly 2-stage | 0.95 (flags not stated) | NEORV32 README, https://github.com/stnolting/neorv32 |

No published Embench IoT 1.0 scores for these cores were collected in the research note, so Embench is compared
only with its own reference, the Cortex-M4 (1.0 per MHz by construction).

## Simulation and the board

The core is deterministic and has no source of timing variation the simulation leaves out: the SRAM, the
fabric and the caches are on the core clock and modelled cycle for cycle. The board bring-up program took the
same cycle counts on the board at 50 MHz as in the simulation of the same build (REQ-FPGA-4 in
[specification.md](specification.md)), so these cycle counts are expected to hold on the board for the same
binaries loaded at the same addresses. That is an expectation, not a measurement: the CoreMark run that meets
the 10-second rule (about 1,300 iterations at 50 MHz and 2.53 CoreMark/MHz; 2,000 gives margin) and the Embench
runs have not been made on the board.

## What was not done

- No board run (above); every figure is simulation.
- Embench is not compared with Spike instruction by instruction (each program retires 4 to 15 million
  instructions in the timed call alone); correctness rests on Embench's own result checks, all 19 of which pass.
  The CoreMark lockstep exercises the same flow, compiler and core.
- `cubic` does not fit the SoC's default 32 KB SRAM (36.3 KB of code and data, most of it newlib's maths
  library); it was run in the 64 KB testbench like the rest.
- The newlib-nano libraries are the rv32imc build (no rv32imac multilib in the xPack release); they contain no
  atomics, so the code is what an rv32imac build would be apart from the compiler version (13.4.0 for the
  library against 13.2.0 for the benchmarks).
