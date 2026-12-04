# Timing study: the critical paths, a plan, and its first step built

**Status.** The FPGA measurement below was made on 1 Dec 2026 and its build is **not committed** (a one-off
constraint change on the soak build; only the numbers were kept, in a working note). The plan below it is a
**proposal**, except step 1b, the multiplier paths, which is **built and measured** (2 Dec 2026,
[below](#step-1b-built-the-multiplier-paths)), and the counter part of step 1a, **built and measured** (3 Dec 2026,
[below](#step-1a-counters-built-the-counter-end-of-the-redirect-loop)). On the FPGA it leaves Fmax where it was, because the FPGA's worst
paths are the redirect and counters (step 1a); as a chip, where the multipliers were the worst paths, it raises the
clock by about 29% on both process kits. Since 3 Dec 2026 the board clock is fixed at 50 MHz (REQ-FPGA-2, met) and performance is specified by
benchmarks ([specification](specification.md)); this study now serves the timing margin at 50 MHz (REQ-FPGA-5) and
the chip estimates, not a higher FPGA clock. Out of context the core reaches 58.7 MHz (2 Dec 2026,
[README, FPGA results](../README.md#fpga-results)).

## Measured (xc7a100t-1, Vivado 2025.2, the soak build, default directives)

| Constraint | Core WNS | Achievable | Notes |
|---|---|---|---|
| 20 ns (50 MHz, as shipped) | +0.565 ns | not found | relaxed: the tool stops once the constraint is met |
| 10 ns (100 MHz, measurement only, not committed) | -7.404 ns | about 17.4 ns, **about 57 MHz** | 13,224 failing paths |

Achievable is the constraint minus the worst slack (10 + 7.404 = 17.4 ns). It is one run from one placement, in a build
that also holds the loader and the dashboard; the out-of-context build (58.7 MHz on 2 Dec 2026, without the loader and dashboard) is a different build and a
different tool run, so the two are close but not directly comparable.

Logic levels of the worst 5,000 paths at 10 ns: clusters at 9 (839 paths), 12 (869), 15 to 16 (951), 18 to 19 (891) and 23 to 24 (652).
At about 0.82 ns per level the budget is about 15 levels for 75 MHz and about 11 for 100 MHz.

Two path families dominate:

1. **The redirect and counter loop** (24 levels, 75 % of the delay in routing): the forwarding compare on `rd_addr_mem`, branch
   resolve, branch target buffer target, the hardware-loop unit's `last_redirect` compare (a carry chain), mispredict, the performance
   events, and the clock-enable of the 64-bit `hpmcounter` in the CSR file.
2. **The mod-q unit of ML-KEM** (20 levels, 60 % logic): the `m_lo` register, a DSP48E1 used combinationally (no
   input, multiplier or output register), a 10-stage carry reduction, a MUXF7, then `mem_result_wb`.

Fabric use in this build: the branch predictor is 4,224 flip-flops (BTB and counters in flops), the register file 992
flip-flops (not distributed RAM), the D-cache in LUT RAM (the I-cache is in block RAM since the two-stage fetch), the CSR file 2,287 LUTs.

## Plan (a proposal: each step is checked by lockstep, the directed tests, the riscv-formal subset and the board soak, and the endpoint families re-measured)

1. **1a, redirect and counters.** Forwarding selects computed one stage early (a registered one-hot); branch target and
   target match in decode; performance events counted one cycle late; the hardware counters as 32 + 32 bits with a
   registered carry; CSR read data registered. **The counter part is built** ([below](#step-1a-counters-built-the-counter-end-of-the-redirect-loop));
   the rest of 1a is still a proposal.
2. **1b, the mod-q pipeline.** DSP48E1 with input, multiplier and output registers; the reduction in its own stage (a Barrett
   constant multiply on a second DSP); the result registered in the unit, with a valid and stall handshake to write-back. Real
   stages with a stall, not `set_multicycle_path`. **Built differently, with the multiply-accumulate as well** (below): no
   new stage for the butterflies, the finish rewritten instead, and a stall only for `gsmul2`.
3. **2, control sets.** Flush only the valid bits; no stall or flush enable on wide datapath registers; replicate the
   remaining high-fanout enables.
4. **3, re-measure** at 10 ns: worst slack and the histogram split by family (counters and CSR, redirect to PC,
   `mem_result_wb`, mod-q, the rest).
5. **4, only if the 12 to 16 level clusters stay routing-bound:** register file in RAM32M (16 primitives, about 64 LUTs), the
   predictor and cache arrays in block RAM indexed from the next PC.

Last resorts: register the redirect (one more cycle per mispredict; measure CPI), tool directives (5 to 10 %), placement
constraints (the working note records a measurement with no gain; that run is not in this repository).

Targets: 75 MHz after steps 1a, 1b and 2; 100 MHz realistic after step 4; about 125 MHz a stretch. These are targets, not
predictions.

**Cost to watch.** Every added pipeline stage changes cycle counts (the CPI table, ML-KEM's cycles on the board): each
change must re-measure and update the figures that quote them, here and on the site.

## Step 1b, built: the multiplier paths

The ASIC estimate ([asic_estimate.md](asic_estimate.md)) grouped every register's worst slack by register. On both
kits the six worst families were multipliers that the FPGA hides in DSP slices: the `dmac` multiply-accumulate (a
forwarding multiplexer, a 16×16 multiply and a 40-bit add, all in EX), the mod-q unit's EX products (behind
forwarding, and for `gsmul2` behind a subtract too), and its MEM stage (the m · q multiply, then reduce, then add or
subtract, three carry chains in series). The RV32M multiply, which already computed in MEM from registered operands,
met 100 MHz on sky130. Next after the multipliers came the instruction address, at about 86 MHz on sky130 and 811 MHz
on ASAP7, so that was the most this step could reach. `asic/report_endpoints.sh` makes the table from any run.

What changed (each a pipeline change with a hazard or a stall, none a timing exception):

| Unit | Before | After | Cost in cycles |
|---|---|---|---|
| `dsp_unit` (`mac`, `dmac`, `msu`, `acc.set*`) | products and the add in EX, from the forwarded operands; acc changed at the EX-to-MEM edge | committed at that edge as before; products in MEM from the registered operands (as RV32M), acc the cycle after | an `acc.rd*` waits while an update is in EX or MEM: two bubbles straight after, one with an instruction between |
| `mq_unit`, `gsmul2` | b − a mod q, then the products, in EX | the difference in EX; the products in a first MEM cycle that holds the pipeline, as `mqmul2` already did | one cycle per `gsmul2` |
| `mq_unit`, the finish in MEM | reduce t = (p + m · q) >> 16, then add or subtract | every candidate (a ± t − k · q, k = 0, 1, 2) at once, two selects (`rtl/core/mq_finish.v`) | none |

**Measured as a chip**, same flow and settings before and after, both after clock-tree synthesis (placement
parasitics) and after routing (extracted parasitics, the figures in [asic_estimate.md](asic_estimate.md)):

| | sky130, before | sky130, after | ASAP7, before | ASAP7, after |
|---|---|---|---|---|
| Worst slack after CTS (10 ns; 1,000 ps) | −4.47 ns | −1.29 ns | −670 ps | −290 ps |
| Clock reached after CTS | 69 MHz | 89 MHz | 599 MHz | 775 MHz |
| **Worst slack routed** | −4.50 ns | **−1.28 ns** | −682 ps | **−280 ps** |
| **Clock reached routed** | 69 MHz | **88.7 MHz (+29%)** | 595 MHz | **781 MHz (+31%)** |
| Worst family, routed | `u_dsp.acc` | `mem_result_wb` (the mod-q finish) | `mem_result_wb` | `mem_result_wb` |
| Next family, routed | `mem_result_wb` | `ex_result_mem`, 96 MHz | `u_dsp.acc` | `imem_addr`, 850 MHz |
| Standard-cell area, routed | 0.703 mm² | 0.711 mm² (+1.2%) | 0.0109 mm² | 0.0111 mm² (+2.0%) |

The timing after clock-tree synthesis, with placement parasitics, was within 10 ps of the routed result on both kits
(−1.29 against −1.28 ns, −290 against −280 ps), so a run to CTS (about 40 minutes) is a sound stand-in for a full
route (2 to 4 hours) when comparing RTL changes.

The mod-q unit's MEM stage is still the worst path on both kits, now within 3% (sky130) and 7% (ASAP7) of the
instruction-address path. What is left on it is the 16×16 m · q multiply-add and its 33-bit carry, which the finish
must wait for; going further would take another stage, at a cycle per butterfly.

**Measured on the FPGA** (out of context, `scripts/vivado_ooc.tcl` at 10 ns, main and this change in turn): Fmax 58.5
→ 58.7 MHz, the same worst path (the forwarding compare into the counters' clock enable, step 1a), 13,659 → 14,073
LUTs, 9,888 → 9,884 registers, 16 → 17 DSP slices. The FPGA gains nothing until step 1a is done; the multipliers were
not its limit.

**Cycles**, the DSP and ML-KEM benchmark suite on main and on this change, in one run each: 64 of the 70 kernels take
the same cycles. The six that change:

| Kernel | main | after | Why |
|---|---|---|---|
| `biquad_mac` | 7,796 | 8,820 (+13.1%) | each output's `acc.rdh` waits two cycles behind its `msu`, and feeds the next sample |
| `fft_stages_dmac` | 8,339 | 9,107 (+9.2%) | each `acc.rdh` waits two cycles behind its `dmac` |
| `fft_stages_packed` | 5,458 | 6,226 (+14.1%) | the same |
| `mlkem_invntt_x` | 7,883 | 8,331 (+5.7%) | `gsmul2`'s second MEM cycle |
| `mlkem_invntt_x2` | 4,169 | 4,553 (+9.2%) | the same |
| `mlkem_polymul_x` | 15,463 | 15,849 (+2.5%) | the inverse NTT inside it |

The whole of ML-KEM-512 (Xbrvdsp build): KeyGen unchanged, Encaps +1,143 cycles (+0.08%), Decaps +1,524 (+0.11%).
The FIR and energy kernels, the plain C, the crypto kernels and the counters cross-check
(`tests/bench/run_hpm_mix.sh`, 0 differences) are unchanged. At a clock 29% faster, every kernel is faster in time;
the one that gains least, `fft_stages_packed`, about 1.13×.

**Verification.**
- The rewritten finish is proven equal to the series form for every input (`tests/formal/sva/mq_finish.sby`: all
  2⁴⁹ values of t, a and q of a lane, for each operation); a seeded fault in one of its conditions fails the proof.
- The ISA suite and the directed tests in lockstep with Spike (147 of 147 applicable tests of the whole runner, `tests/isa/run_isa.sh`, at the time of this change; counts differ between documents because each states its own scope and date), with new cases: `dsp_mac.S` case 18 (reads
  of acc straight behind and one behind an update, `acc.set` and `acc.seth` read straight back, MACs across a jump
  to a new I-cache line) and `mq.S` case 12 (`gsmul2`'s two MEM cycles with an independent `ctadd2`, a dependent
  `gsmul2`, an `mq.zeta` straight behind that must not reach it, a D-cache miss and a store).
- Seeded faults: no `acc.rd*` hold, and a hold only while the update is in EX, each fail `dsp_mac.S`; no `gsmul2`
  hold fails `mq.S` at case 5. The hazard unit's bench and model carry the new cause, with a mutant for it.
- The random streams (40 of 40 in lockstep), the benchmarks and ML-KEM-512 in lockstep with Spike.

## Step 1a, counters built: the counter end of the redirect loop

The worst FPGA path ended at the clock enable of a 64-bit counter. Built (3 Dec 2026, `rtl/core/csr.v`): each of the
sixteen 64-bit counters (`mcycle`, `minstret`, `mhpmcounter3` to `16`) is two 32-bit halves with two registered bits. An
event (after `mcountinhibit`, and unless a write to the low half replaces it) is registered at the end of its cycle as
*pending*, with the carry it makes (the low half was all ones); the next cycle adds the pending event to the low half and the
carry to the high half. The events, and the redirect that makes some of them, therefore reach two flip-flop inputs per
counter and no 64-bit increment or clock enable. A read takes the value the next cycle would store (low half plus the
pending event, high half plus the registered carry), so software, the dashboard port and the testbenches see the counter as
if it counted at once, with the same behaviour for writes and for a read in the cycle a half wraps
([performance_counters.md](performance_counters.md#step-3-counted-one-cycle-late-read-exactly-timing)).
Nothing in the pipeline changed, so no cycle count changes.

**Measured** (Vivado 2025.2, default directives, one run each, tool estimates; before is the build with the B extension on
main, `a169590` plus [b_extension.md](b_extension.md)'s figures of 3 Dec 2026):

| | Before | After |
|---|--:|--:|
| Out of context, WNS at 10 ns | -7.196 ns | **-5.163 ns** |
| Out of context, Fmax | 58.2 MHz | **66.0 MHz** (+7.8 MHz; the run-to-run spread is about 1.5 MHz) |
| Worst path | 24 logic levels, 16.9 ns, 74% routing, ends at the clock enable of a 64-bit counter | 21 logic levels, 15.1 ns, 72% routing: `rd_addr_wb` (forwarding compare) to the pending-event flip-flop of a counter |
| LUTs / flip-flops (out of context) | 15,534 / 10,944 | 15,753 (+219) / 10,989 (+45) |
| Board top: LUTs / FFs | 17,269 / 13,681 | 17,542 / 13,712 |
| Board top: setup slack at 50 MHz (`g_mmcm.clk0`) | +1.540 ns | **+1.960 ns** |
| Soak: setup slack at 50 MHz (`g_mmcm.clk0`) | +0.672 ns | **+1.079 ns** |

The path is shorter by three logic levels and 1.8 ns, not removed: the forwarding compare, the branch resolve and the
event logic are still ahead of the pending flip-flop. What is left of step 1a (the forwarding selects one stage early,
the branch target match in decode) works on that part. The 219 extra LUTs (one run each, so within what a placement
change moves) are not broken down: the new logic is the carry detect, the registered-bit gating and an incrementer on each
half in place of one on 64 bits.

**Verification.**
- The CSR bench (random operations plus a biased stretch around the 32-bit boundary) passes against the unchanged
  cycle-accurate model of the earlier counters, with 51 of 51 coverage bins, including seven late-count cases (a wrap
  then a high-half read, a write in the cycle a half wraps, an event then `mcountinhibit` set, a trap cycle), and 38 of 38
  CSR mutants are killed (18 new, for the pending bit, the carry and the read path).
- `tests/directed/csr_counters_exact.S` (core only): 40 results around events, writes, the boundary and `mcountinhibit`;
  its values come from the build before and it passes on both.
- The ISA suite and directed tests in lockstep with Spike with the pipeline check (182 of 182), and 181 of them leave the
  same retire trace, register results included (counter reads too), as the build before, byte for byte; six batches of
  40 random streams in lockstep (plain, AMO, calls, bitmanip, and bitmanip with AMO and with calls: 240 of 240);
  `tests/bench/run_hpm_mix.sh` (51,762 cycles, 24,101 instructions, 0 differences in 9 snapshots, as before).
- The riscv-formal fast subset (`tests/formal/run_subset.sh fast`, the CI gate, with the registered instruction memory):
  115 of 115 checks pass. Lint is clean with Verilator 5.020 (the CI version, `--unroll-count 1024`) and 5.055.
- Cycle-identical: CoreMark at `-O2` (10 iterations, RTL simulation, built the same way for both) takes 3,765,317 cycles
  by `mcycle` and 3,804,457 in the whole program, 3,132,261 instructions in the timed region, on the build before and on
  this one, and 2.66 CoreMark/MHz in both; the 181 retire traces above carry the same results, so no program's timing
  or counter reads moved. (The 100-iteration run of the earlier documents was not repeated: at about 45 minutes for
  ten iterations in Icarus it would take hours; the 376,532 cycles per iteration here against the documents'
  376,253 is consistent with the first, cold-cache iteration being spread over ten iterations instead of a hundred (not separately measured); the comparison of the
  two builds does not depend on it.)

