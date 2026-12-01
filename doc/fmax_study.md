# Raising the clock: a measurement at 10 ns, and a plan (not done)

**Status.** The measurement below was made on 1 Dec 2026 and its build is **not committed** (a one-off constraint
change on the soak build; only the numbers were kept, in a working note). The plan below it is a **proposal**: nothing
in it is built, and the Fmax requirement (REQ-FPGA-2, 100 MHz) stays **Not met** (63.9 MHz out of context,
[README, FPGA results](../README.md#fpga-results); 50 MHz on the board).

## Measured (xc7a100t-1, Vivado 2025.2, the soak build, default directives)

| Constraint | Core WNS | Achievable | Notes |
|---|---|---|---|
| 20 ns (50 MHz, as shipped) | +0.565 ns | not found | relaxed: the tool stops once the constraint is met |
| 10 ns (100 MHz, measurement only, not committed) | -7.404 ns | about 17.4 ns, **about 57 MHz** | 13,224 failing paths |

Achievable is the constraint minus the worst slack (10 + 7.404 = 17.4 ns). It is one run from one placement, in a build
that also holds the loader and the dashboard; the out-of-context figure of 63.9 MHz is a different build and a
different tool run, so the two are not a contradiction and are not directly comparable.

Logic levels of the worst 5,000 paths at 10 ns: clusters at 9 (839 paths), 12 (869), 15 to 16 (951), 18 to 19 (891) and 23 to 24 (652).
At about 0.82 ns per level the budget is about 15 levels for 75 MHz and about 11 for 100 MHz.

Two path families dominate:

1. **The redirect and counter loop** (24 levels, 75 % of the delay in routing): the forwarding compare on `rd_addr_mem`, branch
   resolve, branch target buffer target, the hardware-loop unit's `last_redirect` compare (a carry chain), mispredict, the performance
   events, and the clock-enable of the 64-bit `hpmcounter` in the CSR file.
2. **The mod-q unit of ML-KEM** (20 levels, 60 % logic): the `m_lo` register, a DSP48E1 used combinationally (no
   input, multiplier or output register), a 10-stage carry reduction, a MUXF7, then `mem_result_wb`.

Fabric use in this build: the branch predictor is 4,224 flip-flops (BTB and counters in flops), the register file 992
flip-flops (not distributed RAM), the caches no block RAM, the CSR file 2,287 LUTs.

## Plan (a proposal: each step is checked by lockstep, the directed tests, the riscv-formal subset and the board soak, and the endpoint families re-measured)

1. **1a, redirect and counters.** Forwarding selects computed one stage early (a registered one-hot); branch target and
   target match in decode; performance events counted one cycle late; the hardware counters as 32 + 32 bits with a
   registered carry; CSR read data registered.
2. **1b, the mod-q pipeline.** DSP48E1 with input, multiplier and output registers; the reduction in its own stage (a Barrett
   constant multiply on a second DSP); the result registered in the unit, with a valid and stall handshake to write-back. Real
   stages with a stall, not `set_multicycle_path`.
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
