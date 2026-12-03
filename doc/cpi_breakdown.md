# CPI breakdown: where the cycles go

Every cycle in which no instruction retires is charged to exactly one cause, and
CPI is written in the form of H&P 6th ed. App. C: CPI = 1 + the sum, over causes,
of stall cycles per instruction. The tool is `tests/bench/cpi_breakdown.py`; it reads
the `+pipe=` trace ([pipeline_trace.md](pipeline_trace.md)) as a stream, so the
multi-million-cycle ML-KEM runs go through a named pipe without touching the disk
(`tests/bench/run_kem_cpi.sh`). The core retires at most one instruction per cycle, so
cycles - retired is the number of lost cycles, and the tool exits 1 if the causes do
not add up to it, for any window.

Tools: Verilator 5.020 for the runs below (Icarus 12 gives byte-identical pipeline
traces on the micro-test, and the same cycle count for the DSP run; see
`tests/bench/sim.sh`), riscv64-unknown-elf-gcc `-O2`. The benchmark tables below were measured again on 3 Dec 2026
(Verilator 5.055) for the default build with the 8 KB I-cache and call and return prediction
([branch_prediction.md](branch_prediction.md#jumps-calls-and-returns)); the micro-test is unchanged.

## How a cycle gets its cause

Each pipeline register carries a tag: an instruction, or a bubble with the reason it
was made. The tags advance by the rules in the table in
[pipeline_trace.md](pipeline_trace.md) (cleared, loaded or held, from the previous
cycle's stall and flush signals). A cycle in which WB holds a bubble is charged to
that bubble's tag; a cycle in which MEM is held is charged to the hold. When several
things happen in one cycle, the RTL decides, and the tool follows it:

1. A held MEM stage (`mem_stall`) freezes everything, and the cycle goes to the D side
   if `dmem_stall`, else the I side, else to the second cycle of the mod-q multiplier.
   Nothing else is charged in it.
2. A flush beats a stall (`hazard_unit.v:112-118`: a mispredict overrides the load-use
   stall). Among flushes: trap, then MRET, then mispredict, then FENCE.I.
3. A multiply/divide stall freezes EX before any use hazard is looked at
   (`hazard_unit.v:99`), so a load-use that coincides with it is charged to the divide.
4. An I-cache miss makes a bubble in ID only if nothing older was squashed in the
   same cycle (rule 2).
5. What is left: the first cycles (pipeline fill, in "other") and a 32-bit instruction
   straddling two fetch words ("straddle").

The cause columns:

| Column | What it counts |
|---|---|
| load-use, mul-use, csr-use | the one bubble each hazard inserts in EX |
| mul/div busy | EX frozen by the divider, and the second cycle of the mod-q multiplier |
| mispredict | the three bubbles of a branch resolved wrongly in EX (two squashed, one waiting for the redirect to reach the cache) |
| trap/mret/fence.i | flushes by a trap or interrupt, MRET, FENCE.I |
| I-cache miss | MEM is held, or ID is empty, because instruction fetch waits on a fill |
| D-cache miss | MEM held on the data side: a line fill, a store waiting for the write buffer, or an uncached access. The trace cannot tell these apart, and the benchmarks touch no peripheral, so it is nearly all fills and write-buffer waits |
| straddle | fetch delivered the first half of a 32-bit instruction only |
| other | pipeline fill |

The attribution was checked against an independent one: `scripts/pipeview.py`'s
`lost_cycles()` traces each bubble back to its origin, where this tool moves tags
forward. The two agree on every lost cycle of the micro-test (1,460) and of the whole DSP program (472,995) (`--crosscheck`).

## Two predictions from `hazard_unit.v`, measured

`tests/bench/cpi_micro.S` runs 16 repeats of a pattern, twice, and measures the second
pass between markers (`tests/bench/run_cpi_micro.sh`, in CI).

* A load followed by an instruction that uses it costs exactly one bubble: 16 pairs
  take 16 cycles more than 16 pairs with an independent second instruction, and the
  breakdown puts all 16 under load-use. A multiply (result ready after MEM) and a CSR
  read (read in MEM) behave the same way: one bubble each.
* A branch resolves in EX, so when it is wrong the instruction in ID and the one being
  fetched are squashed (`flush_id`, `flush_ex`) and the target is requested one cycle later (`fetch_wait`: the
  I-cache is read a cycle ahead, so the fetch of the target cannot start in the cycle
  of the redirect): three bubbles. 16 mispredicted branches
  cost 48 cycles, whether the error is a taken branch predicted not taken or the other way.

```
region (16 repeats)                                      cycles instrs  lost cycles by cause
load then dependent add                                      48     32  {'load-use': 16}
load then independent add                                    32     32  none
mul then dependent add                                       48     32  {'mul-use': 16}
mul then independent add                                     32     32  none
csrr then dependent add                                      48     32  {'csr-use': 16}
csrr then independent add                                    32     32  none
16 taken branches, counter 00: predicted not taken           64     16  {'mispredict': 48}
16 taken branches, counter 01: predicted not taken           64     16  {'mispredict': 48}
16 taken branches, counter 10: predicted taken               16     16  none
16 taken branches, counter 11: predicted taken               16     16  none
16 not-taken branches, counter 11: predicted taken           96     48  {'mispredict': 48}
16 not-taken branches, counter 10: predicted taken           96     48  {'mispredict': 48}

cost per load-use: 1 bubble; the dependent region takes 16 cycles more than the independent one for 16 pairs (hazard_unit.v predicts 1 per pair: 16)
cost per mispredicted branch: 3 bubbles (prediction: 3. The branch resolves in EX, so the instruction in ID and the one being fetched are squashed (flush_id and flush_ex), and the target is requested the cycle after (fetch_wait): the I-cache is read one cycle ahead)
```

The pattern also shows the 2-bit counter's hysteresis: after a not-taken warm-up the
counters sit at 00, so the first two taken passes are both mispredicted (00 to 01, then
01 to 10) and the third is right.

One thing that did not match the first guess: with the loop-back branch of the test at
an address that shares a BTB entry with one of the 16 branches (the BTB has 64
entries, indexed by pc[6:1], so two branches 128 bytes apart collide), one branch of
the 16 was mispredicted on every "predicted taken" pass. The final program places the
loop branch away from all of them. Also: until December 2026 JAL and JALR never trained the predictor, so a
call and its return cost three bubbles each time; now the BTB learns jumps and a return-address stack predicts
returns, and a predicted jump costs nothing.

## Benchmarks

CPI per kernel, warm caches, between the markers of `bench_report.py` (the window is
the cycles strictly between the two markers, which is one cycle fewer than
`bench_report.py` counts). Each cause column is stall cycles per instruction, so
CPI = 1 + the row's columns. "-" is zero. Plain kernels come first, then their
extension variants (`_mac`, `_agu2`, `_dmac`, `_zk`, `_clmul`, `_x`).

| benchmark | instrs | cycles | CPI | load-use | mul-use | csr-use | mul/div busy | mispredict | trap/mret/fence.i | I-cache miss | D-cache miss | straddle | other | largest |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|
| fir | 8146 | 9472 | 1.163 | - | 0.126 | - | - | 0.024 | - | 0.005 | - | 0.008 | - | mul-use |
| fir_mac | 6799 | 8061 | 1.186 | 0.151 | - | - | - | 0.029 | - | 0.006 | - | 0.000 | - | load-use |
| fir_agu2 | 4818 | 5119 | 1.062 | - | - | - | - | 0.041 | - | 0.008 | - | 0.013 | - | mispredict |
| fir_dmac | 3549 | 3952 | 1.114 | - | - | - | - | 0.084 | - | 0.011 | 0.001 | 0.018 | - | mispredict |
| energy | 2571 | 2847 | 1.107 | - | 0.100 | - | - | 0.002 | - | 0.005 | - | 0.000 | - | mul-use |
| energy_mac | 1038 | 1314 | 1.266 | 0.247 | - | - | - | 0.006 | - | 0.013 | - | 0.001 | - | load-use |
| energy_agu2 | 404 | 425 | 1.052 | - | - | - | - | 0.015 | - | 0.032 | - | 0.005 | - | I-cache miss |
| biquad | 13867 | 14454 | 1.042 | 0.000 | - | - | - | 0.001 | - | 0.001 | 0.003 | 0.037 | - | straddle |
| biquad_mac | 7728 | 8810 | 1.140 | 0.000 | 0.133 | - | - | 0.002 | - | - | 0.005 | 0.000 | - | mul-use |
| fft_bitrev | 934 | 1306 | 1.398 | - | - | - | - | 0.340 | - | - | 0.056 | 0.002 | - | mispredict |
| fft_bitrev_agu | 338 | 422 | 1.249 | 0.189 | - | - | - | 0.018 | - | 0.038 | - | 0.003 | - | load-use |
| fft_stages | 9378 | 10553 | 1.125 | 0.000 | 0.020 | - | - | 0.014 | - | - | 0.050 | 0.041 | - | D-cache miss |
| fft_stages_dmac | 7253 | 9103 | 1.255 | 0.053 | 0.106 | - | - | 0.018 | - | - | 0.078 | 0.000 | - | mul-use |
| sha256 | 25783 | 26343 | 1.022 | 0.000 | - | - | - | 0.003 | - | 0.001 | 0.017 | 0.000 | - | D-cache miss |
| sha256_zk | 13918 | 14323 | 1.029 | - | - | - | - | 0.005 | - | - | 0.024 | 0.001 | - | D-cache miss |
| aes128 | 93345 | 105119 | 1.126 | 0.027 | - | - | - | 0.074 | - | 0.000 | 0.010 | 0.014 | - | mispredict |
| aes128_zk | 4873 | 5046 | 1.036 | 0.000 | - | - | - | 0.011 | - | 0.003 | 0.021 | 0.000 | - | D-cache miss |
| crc32_table | 2571 | 2833 | 1.102 | 0.100 | - | - | - | 0.002 | - | - | - | - | - | load-use |
| crc32_clmul | 660 | 683 | 1.035 | - | - | - | - | 0.014 | - | 0.020 | - | 0.002 | - | I-cache miss |
| crc32_bitwise | 15627 | 16428 | 1.051 | - | - | - | - | 0.050 | - | 0.002 | - | 0.000 | - | mispredict |
| mlkem_polymul | 76143 | 93292 | 1.225 | 0.040 | 0.153 | - | - | 0.022 | - | 0.000 | 0.010 | 0.000 | - | mul-use |
| mlkem_polymul_x | 10040 | 15542 | 1.548 | 0.018 | - | - | 0.070 | 0.010 | - | 0.003 | 0.445 | 0.003 | - | D-cache miss |

ML-KEM-512, one operation each, from the whole-program run (`run_kem_cpi.sh`, 64-bit Keccak; "ref" is
the reference arithmetic, "ext" the Xbrvdsp kernels):

| benchmark | instrs | cycles | CPI | load-use | mul-use | csr-use | mul/div busy | mispredict | trap/mret/fence.i | I-cache miss | D-cache miss | straddle | other | largest |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|
| ML-KEM-512 ref KeyGen | 857247 | 1206530 | 1.407 | 0.057 | 0.024 | - | - | 0.019 | - | 0.002 | 0.305 | 0.001 | - | D-cache miss |
| ML-KEM-512 ref Encaps | 908380 | 1309878 | 1.442 | 0.055 | 0.038 | - | 0.028 | 0.019 | - | 0.002 | 0.300 | 0.001 | - | D-cache miss |
| ML-KEM-512 ref Decaps | 1043092 | 1487066 | 1.426 | 0.052 | 0.048 | - | 0.032 | 0.020 | - | 0.001 | 0.271 | 0.001 | - | D-cache miss |
| ML-KEM-512 ext KeyGen | 735908 | 1064492 | 1.447 | 0.061 | 0.001 | - | 0.001 | 0.017 | - | 0.003 | 0.363 | 0.001 | - | D-cache miss |
| ML-KEM-512 ext Encaps | 737966 | 1090255 | 1.477 | 0.060 | 0.002 | - | 0.038 | 0.018 | - | 0.004 | 0.356 | 0.001 | - | D-cache miss |
| ML-KEM-512 ext Decaps | 792801 | 1173519 | 1.480 | 0.058 | 0.003 | - | 0.047 | 0.019 | - | 0.004 | 0.348 | 0.001 | - | D-cache miss |


## With the B extension

The B extension (Zba, Zbb, Zbs) does not change how a cycle gets its cause: a B instruction is ready at the end of EX, so it adds no bubble of its
own, and the nine causes above are the whole list. What it changes is the program: with `-march=..._zba_zbb_zbs` the compiler emits fewer
instructions, so the same lost cycles are shared over fewer retired ones. CoreMark, 10 iterations (the run of `CPI=1 tests/coremark/run_coremark.sh`; simulation; causes
summed to cycles minus instructions for every row, as above), the default build and the B build side by side
([b_extension.md](b_extension.md), [industry_benchmarks.md](industry_benchmarks.md#before-and-after-the-b-extension)):

| benchmark | instrs | cycles | CPI | load-use | mul-use | csr-use | mul/div busy | mispredict | trap/mret/fence.i | I-cache miss | D-cache miss | straddle | other | largest |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|
| CoreMark `-O2` | 3132260 | 3765334 | 1.202 | 0.065 | 0.030 | - | - | 0.068 | - | 0.001 | 0.012 | 0.027 | - | mispredict |
| CoreMark `-O2`, with B | 3037492 | 3655502 | 1.203 | 0.068 | 0.031 | - | - | 0.064 | - | 0.001 | 0.012 | 0.029 | - | load-use |
| CoreMark `-O3 -funroll-loops` | 2806597 | 3327843 | 1.186 | 0.073 | - | - | - | 0.051 | - | 0.018 | 0.023 | 0.020 | - | load-use |
| CoreMark `-O3 -funroll-loops`, with B | 2705949 | 3197047 | 1.181 | 0.077 | - | - | - | 0.047 | - | 0.016 | 0.025 | 0.017 | - | load-use |

The CPI stays at 1.20 (`-O2`) and 1.18 (`-O3`): the speed-up is the 3.0% and 3.6% fewer instructions. In cycles per iteration the load-use cost is
about the same (20,400 and 20,700 at `-O2`), the straddle cost 8,500 and 8,800, and the mispredict cost falls from about 21,300 to 19,400, because the
rebuilt code has a different mix of branches that lose their BTB entry (the predictor is the same RTL); the 10-iteration table does not say more than that.

## The largest cause, and what it suggests

* **The compute kernels lose little, and to hazards the compiler or an extension
  removes.** Plain FIR loses 0.126 per instruction to mul-use (one bubble per tap);
  with the MAC it becomes load-use 0.151; the address-generating load (`fir_agu2`) takes
  that away too, and CPI falls to 1.062. After that the loop-exit mispredict is what
  is left (0.041), which only a loop predictor or the hardware loop removes.
* **Branchy code pays for mispredicts.** `fft_bitrev` has 0.340 per instruction
  (data-dependent branches, 3 cycles each); `aes128` 0.074; bitwise CRC 0.050. The
  predictor experiment ([branch_prediction.md](branch_prediction.md), if present) measures what better prediction buys.
* **Memory dominates once the arithmetic is fast.** The `_x` ML-KEM polymul spends
  0.445 cycles per instruction waiting on the D side, and its CPI of 1.548 is almost
  all that (0.070 more is `gsmul2`'s and `mqmul2`'s second MEM cycle, counted under mul/div busy). The whole of ML-KEM-512 runs at CPI 1.41 to 1.48, with the D-cache at
  0.27 to 0.36 per instruction; with the 8 KB I-cache its instruction fetch costs almost nothing (0.001 to 0.004;
  0.18 to 0.26 with the 2 KB I-cache). The Xbrvdsp kernels
  cut the instruction count but raise the CPI, because the cache share does not shrink
  with them. With a 2 KB data cache of 16-byte lines this is the next thing to change:
  a bigger or better-organised data cache would pay more than any further arithmetic work.
* **The pipelined multiply-accumulate costs the kernels that read acc at once.** Since the
  multipliers were pipelined for the clock rate ([fmax_study.md](fmax_study.md), step 1b), an
  `acc.rdh` waits two cycles behind the MAC before it: `biquad_mac` loses 0.133 per instruction
  and `fft_stages_dmac` 0.106 to it (both filed as mul-use). Every other kernel is unchanged.
* **Jumps, calls and returns.** Since the BTB learns jumps and a return-address stack predicts returns,
  a jump in a loop costs nothing once the loop has run once: `biquad`, whose inner loop the compiler closes
  with an unconditional `j` (a JAL) back to its top, went from CPI 1.153 (0.112 per instruction to
  mispredicts) to 1.042 (0.001). ML-KEM's mispredict column fell from 0.019 to 0.029 (2 KB I-cache, before) to 0.017 to 0.020; the
  other kernels moved by a few cycles.
* **Nothing in these kernels traps, takes an interrupt, or executes FENCE.I**, so
  trap/mret/fence.i and csr-use are zero throughout.
