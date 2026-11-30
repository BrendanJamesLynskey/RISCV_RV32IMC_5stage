# Leakage assessment of the masked ML-KEM Decaps (simulated)

`doc/masked_mlkem.md` splits the secret key into shares so that no single register holds it. Whether that works on
this pipeline is a question about *power*, not about the algorithm. This page is the answer in a model: a
fixed-versus-random t-test (TVLA) on **simulated** power traces, made from the RTL's own register activity.

**Status.** Simulated only (`REQ-SEC-7` in `doc/specification.md`, "partly met"). Every number and plot here is
labelled *simulated, Hamming-distance model* (or *weight model*). Nothing is measured on the board: the noise level is
a **placeholder** until the D9-pre sensor and D9c board captures calibrate it, so the traces-needed figures below say
what the model's noise implies, not what a real attacker would need. **Glitches are not modelled**, the weights are all
equal, and a pass in this model is not a claim about silicon.

## Headline

* The test can fail: the unmasked builds and the deliberately broken-mask build fail it by a wide margin.
* **Before the fix, the masked build failed it too** in the toggle (Hamming-distance) model: the decode with |t| 18.8
  and the compare of shares with |t| 199.3 (threshold 4.5). The two shares of a value passed through the
  pipeline's registers one after the other, so the toggle count between them was `share_a XOR share_b`, the unmasked value. That is
  transition leakage in the pipeline, not a flaw of the masking algorithm.
* **After the fix** (the share operations written so that shares never meet in the pipeline: `doc/masked_mlkem.md`, "Why pipelines
  break masking, and the fix"; one constant write between the handling of different shares, cleared destinations, fixed registers)
  the masked decode and the masked compare of shares **pass first order in the toggle model at the placeholder noise (sigma 5) and
  without noise (sigma 0)**: largest |t| 3.9 and 3.5, N 1962 (946 / 1016) and 1962 (962 / 1000).
  Without noise the largest |t| is 3.4 and 3.2: **no residual above 4.5 remains in the model**.
  The deliberately broken mask and the unmasked builds still fail, and the null runs (identical inputs, random labels) pass.
* **Second order still fails**, as theory says: on the separated compare the second-order test finds |t| 31.5 where first order finds
  3.0. First-order masking was never meant to stop it.
* The cost of the separation is nil once the code is small: the separated Decaps takes 2,222,757 cycles against 2,224,027 for the first
  masked version and 1,717,973 unmasked (`doc/masked_mlkem.md`, Cost).
* What this is not: a measurement. Hamming-distance model of RTL registers with equal weights, white Gaussian noise of a placeholder
  size, no glitches, no clock tree, no supply network. It supports one point, the one the brief suspected: **a masked program on a
  pipeline can leak through a path the source does not show**, the leak is findable and fixable in software, and the fix is
  fragile (below).

## What TVLA shows, and what it does not

TVLA (test vector leakage assessment) compares two sets of traces: the device processing a *fixed* secret and the
same device processing *random* secrets, interleaved at random. At each point of the trace it computes Welch's t
between the two sets. If the data have no effect on the power at that point, t stays within a few units of zero; a
value beyond 4.5 in magnitude, repeated in an independent half of the traces, is the conventional sign that the
power depends on the data.

It shows: *there is* a first-order data dependence at that point, found without knowing the algorithm or the leak.
It does not show:

* **Security.** A pass says "no difference seen with this many traces at this noise"; more traces or less noise can
  find one. The threshold is a convention, not a bound on an attacker.
* **That a failure is exploitable.** It says power depends on the class, not that a key can be recovered (that is the
  key-recovery demonstration, D9d).
* **Anything beyond first order**, unless the second-order test is run (below).
* **Which secret.** Fixed-versus-random on one value says nothing about a different value.
* **Anything about the board.** Here the traces come from a model.

## The power model

`tests/leakage/leak_probe.vh` is included into the ISA testbench (`tests/isa/tb_isa.v`, under `-DLEAK_PROBE`) and
records, for every clock cycle between `BENCH_MARK(1)` and `BENCH_MARK(2)`, from the core's own registers (Verilator
5.048):

| Column | What it counts (per cycle) |
|---|---|
| `pipe_data` | toggles (Hamming distance to the previous cycle) of the data-carrying pipeline registers: EX operands, MEM result, store data and operand, WB result, CSR read, WB store data and address |
| `pipe_ctrl` | toggles of the pc and instruction registers of ID, EX, MEM, WB |
| `rf` | the register file: old value of the destination against the value written, plus the toggles of the write-data wire |
| `bus` | toggles of the data port: address, write data, read data |
| `hw_pipe`, `hw_rf`, `hw_bus` | the Hamming weight (number of ones) of the same pipeline registers, of the register-file write data, and of the data port |

Three power models are built from these, each with **equal weight per toggle or per set bit** (a placeholder, not
calibrated): `HD` (the four toggle columns, the brief's model and the headline), `HW` (the three weight columns),
`HD+HW` (all seven). Gaussian noise of standard deviation sigma (in toggle units per cycle) is added per cycle and per
trace; **sigma = 5 is a placeholder** (the per-cycle toggle count is about 20 to 200, so 5 is moderate noise), and
the tables also show the sweep over sigma, including sigma 0, the noiseless residual.

### Limits of the model

* It is a **count of register and wire activity at the RTL**. No glitches, no clock tree, no gate-level or routing
  capacitance, no SRAM array activity, no power-supply network, no ADC. Real current is a weighted, filtered sum
  of these and more; the weights are all 1 here. **Glitches in particular are not modelled**, and they are where
  hardware masking usually fails: a pass here says nothing about them.
* **Equal weights** make the pipeline's wide registers count as much as a single wire; a real chip does not.
* The **data port counts idle-cycle values** too (the wires toggle on non-memory instructions in this RTL), which a
  gated design might not. The same holds for the register read ports, which follow the instruction's bit fields.
* **Noise is Gaussian and white, sigma a placeholder.** Real noise is coloured (switching of the buck converter) and
  has structure; there is no jitter or misalignment model.
* **Short windows from a warm core.** Every trace starts with caches and predictor in the state the previous trace
  left them (the first 8 traces of each run are dropped). A few traces per run (about 1.5 to 3%, at a fixed period of the
  trace index, unrelated to the class) are longer from a cache-line refill of the harness's input table; they cannot be aligned
  by cycle count and are dropped (the count is in each result).
* **The model sees only what the simulation executes**: the compiled code with this compiler's register allocation and
  scheduling at `-O2`, and the assembly routines as written. A different compiler or flags could move a leak.
* The windows are short pieces of Decaps (below), not a whole Decaps: leakage between windows is not covered.
* **Harness leaks, found and removed.** Several leaks found by the t-test were the harness's, not the code's: the input
  preparation left class-dependent values in caller-saved registers and in the stack words the window then used (the first
  write of the window toggled the register file by old XOR new; the first store made the cache return the old line on the
  data port), and C code that read the two output shares back into one register. The harness now clears the registers and the
  stack below its frame outside the window (`LEAK_SCRUB`, `leak_scrub_stack` in `tests/leakage/leak_main.c`) and leaves
  the decode's output in a static array that nothing in C reads. The same effects would exist in any real caller of the masked
  code: **a register or stack word that still holds an unshared value when a masked routine starts is a leak the routine
  cannot prevent.**

## The windows and the classes

| Window | What it runs | Fixed class | Random class |
|---|---|---|---|
| Message decode | two coefficients through the masked decode (`decode_bit_acc`, or `decode_bit` for `MASK_SEP=0`), the unmasked `Compress_1`, or the broken-mask decode; the shares are fresh and random for every trace | `x = 1234` for both | `x` uniform in `[0, q)` |
| Decode, bit-matched | the same, with the random class limited to `[833, 2496]` so the decoded bit is the same in both classes | as above | as above |
| Compare, as built | `compare_masked` over the whole 768-byte ciphertext; `c'` arrives unshared, as it does in Decaps today | `c' = c` | `c'` uniform |
| Compare of shares | the real `compare_step` and `compare_tree` over 48 words, with `c'` already split into boolean shares (what a masked re-encryption would hand over) | `c' = c` | `c'` uniform |
| Compare, C-level experiments | the same loop with one, or with five, constant writes between uses of different shares, written in C (the first attempt at the fix) | as above | as above |
| AES-128 round 1 | plaintext XOR round-0 key, then one round of `aes32esmi` (Zkne): the first-round S-box, ShiftRows, MixColumns; **unmasked only: no masked AES exists on this core** | a fixed plaintext | a uniform plaintext |

Inputs are made before the window (in a separate piece of code; its activity is not in the trace); the shares and
masks are fresh per trace, from a per-trace seed. The masks in these runs come from that seed through the
masked code's own generator, not from the Zkr entropy source.

## Method

* Classes are interleaved at random. N is stated in every result with the fixed and random counts.
* Welch t at every cycle; |t| above 4.5 is a fail **only if** the same point also exceeds 4.5 with the same sign in
  both of two independent halves of the traces (odd and even trace index): the usual protection against a single
  false alarm.
* **Second order**: each point is centred on its class mean, the product of two points is t-tested between the
  classes, over all pairs of a window.
* **The test can fail and can pass** (`tests/leakage/tvla.py selfcheck`, `doc/leakage/selfcheck.json`): synthetic
  traces with a planted first-order leak (found, at the planted point only); pure noise (200 runs of 200 points: no
  detection); a planted second-order leak, two points that are the two shares of the class bit (not seen at first
  order, found at second order at the planted pair); second-order on pure noise (not found); and a flat window (no
  division by zero).
* **A null run**: the same code, every trace given the fixed-class input, the class labels random. It must pass, and
  it does: that is the check that the harness itself, not the code under test, makes no difference between labels.

## Results

| Result | Build | N (fixed / random) | cycles | HD model max abs t | HW model max abs t | HD+HW model max abs t |
|---|---|---|---|---|---|---|
| Message decode, unmasked | unmasked | 3992 (2011 / 1981) | 93 | 82.7 (FAIL) | 60.4 (FAIL) | 77.4 (FAIL) |
| Message decode, masked, before the fix (no share separation) | masked | 2992 (1480 / 1512) | 2999 | 18.8 (FAIL) | 3.3 (pass) | 16.4 (FAIL) |
| Message decode, masked, shares separated | masked | 1962 (946 / 1016) | 3799 | 3.9 (pass) | 3.9 (pass) | 3.9 (pass) |
| Message decode, broken mask | broken | 3992 (2011 / 1981) | 163 | 25.7 (FAIL) | 29.5 (FAIL) | 28.0 (FAIL) |
| Decode, unmasked, bit-matched classes | unmasked | 3992 (2011 / 1981) | 93 | 85.4 (FAIL) | 60.5 (FAIL) | 82.7 (FAIL) |
| Decode, masked, shares separated, bit-matched classes | masked | 2946 (1449 / 1497) | 3799 | 3.5 (pass) | 3.5 (pass) | 3.7 (pass) |
| Decode, broken mask, bit-matched classes | broken | 3992 (2011 / 1981) | 163 | 11.1 (FAIL) | 15.1 (FAIL) | 12.2 (FAIL) |
| Re-encryption compare, unmasked | unmasked | 976 (462 / 514) | 5500 | 97.5 (FAIL) | 112.9 (FAIL) | 170.2 (FAIL) |
| Re-encryption compare, masked, shares separated (c' arrives unshared) | masked | 492 (234 / 258) | 22848 | 27.4 (FAIL) | 28.9 (FAIL) | 29.3 (FAIL) |
| Compare of shares (c' arrives shared), before the fix | masked | 1932 (943 / 989) | 1803 | 199.3 (FAIL) | 3.4 (pass) | 119.7 (FAIL) |
| Compare of shares (c' arrives shared), shares separated | masked | 1962 (962 / 1000) | 3527 | 3.5 (pass) | 3.2 (pass) | 2.9 (pass) |
| Compare of shares, one constant write between shares (C-level experiment) | masked | 1960 (957 / 1003) | 2068 | 22.0 (FAIL) | 3.2 (pass) | 13.7 (FAIL) |
| Compare of shares, five constant writes between shares (C-level experiment) | masked | 1960 (957 / 1003) | 3866 | 3.3 (pass) | 3.2 (pass) | 3.3 (pass) |
| Null run: masked decode, shares separated, identical inputs, random labels | masked | 1962 (1008 / 954) | 3799 | 3.2 (pass) | 3.5 (pass) | 3.5 (pass) |
| Null run: masked compare of shares, shares separated, identical inputs, random labels | masked | 1962 (962 / 1000) | 3527 | 3.7 (pass) | 3.2 (pass) | 3.3 (pass) |
| Null run: five-write C-level compare, identical inputs, random labels | masked | 1960 (961 / 999) | 3866 | 4.0 (pass) | 3.7 (pass) | 3.7 (pass) |
| AES-128 first round, Zkne, unmasked | unmasked | 5992 (2998 / 2994) | 55 | 160.7 (FAIL) | 67.4 (FAIL) | 127.1 (FAIL) |

All of these are simulated; N is the number of traces used (after the dropped ones), cycles the window length, sigma 5.
"FAIL" means a point above 4.5 that is confirmed in both halves. The plots are `doc/leakage/<name>_<model>.png`, the
numbers `doc/leakage/<name>.json` (including the largest |t| against traces used, the largest |t| by column, and the
sweep over sigma). `before` rows are the code of the first masked version (`-DMASK_SEP=0`, plain C), `after` rows the
shipped code (`MASK_SEP=1`).

### Reading the table

**Unmasked and broken mask fail, as they must.** The unmasked decode, compare and AES round, and the deliberately
broken-mask decode, all fail by a wide margin (largest |t| in the toggle model 82.7, 97.5, 160.7 and
25.7). The broken mask adds the two shares in one register; in the weight model it fails clearly (29.5) and the correct
masked decode does not (3.9), so the test **can tell the broken mask from the real one in the value model**.

**Before the fix: the masked build fails in the toggle model, and the cause is shown.** The masked decode (18.8) and the compare
of shares (199.3) fail. The pipeline trace at the leaking cycles of the compare shows the two instructions writing the two
shares of the running AND result back to back, and in the fixed class the two write-back values XOR to `0xFFFFFFFF`, the unmasked
equality word, in every trace. In the decode, at the cycles where the two output shares of the first coefficient are written the
XOR of the two values is the decoded bit. The pipeline register or the write-back wire goes from share A to share B and the toggle
count is share A XOR share B. In the weight model (value leakage, the number of ones) the same code passes (decode 3.3, compare of
shares 3.4): the leak is purely a transition leak, which a weight-only model cannot see. (An earlier version of this page
reported weight-model failures for these windows; they were the harness's, below.)

**Constants written between the shares in C: one write is not enough, five are, and neither is a fix.** In the experiment in
`leak_windows.inc` (empty `asm` statements hold the compiler in place and constants are written between uses of different
shares), one constant write takes the compare of shares from 199.3 to 22.0 and five take it to
3.3 (3.5 without noise), at 2.1 times the window length. (The previous version of this page
reported 4.9 and a noiseless residual of 22 for five writes; part of that was the harness, below.) That shows that keeping shares
a pipeline apart removes the leak in the compare, but it holds for the registers this compiler happened to allocate in
this window. A first attempt to put the same idea into the real decode and compare in C (every share operand pinned, constant
writes between shares) did not pass: the compare had |t| about 60 without noise and 29 at sigma 5, with the harness as it was then
(registers scrubbed; the stack scrub and the branch-free preparation came later). Taking that apart one cycle at a time (what each pipeline stage held, from the pipeline trace) is what produced the
five mechanisms in `doc/masked_mlkem.md`: consecutive shares in the stage registers, a stale read of a register about to be
overwritten by a forwarded value, the register-file toggle of old XOR new, the register read ports driven by the immediate field of
an unrelated instruction, and compiler moves and spills (and the cache returning the old content of a stack line on a store).

**After the fix: the separated decode and compare pass in the toggle model.** With the share operations in assembly (cleared
destinations, a fixed number of constant writes between shares, fixed registers, no register named by an immediate), the decode has
largest |t| 3.9 (HD) and 3.9 (weight) at sigma 5 and 3.4 (HD) at sigma 0; the compare of shares has 3.5, 3.2 and 3.2. The bit-matched decode
(decoded bit the same in both classes) gives 3.5 (HD), so the decode leaks neither the coefficient nor the bit. The column-by-column
breakdown (`max_abs_t_by_column` in the JSON) has no column above 4.5. The null runs (identical inputs, random labels) are
3.2 for the decode and 3.7 for the compare: the harness makes no difference between labels.

**How many constant writes are needed.** The shipped code is built with `MASK_SEP` constant writes between the handling of
different shares (`SEP=<n> tests/leakage/run_leak.sh`). The sweep, on the compare of shares and on the decode, at sigma 0 and 5
(`MASK_SEP=0` is the first version, plain C):

| Window | MASK_SEP | N | cycles | HD, sigma 0 | HD, sigma 5 | HW, sigma 5 |
|---|---|---|---|---|---|---|
| Compare of shares | 0 (plain C, the first version) | 1932 | 1803 | 217.9 (FAIL) | 199.3 (FAIL) | 3.4 (pass) |
| Compare of shares | 0a (assembly, no constant write) | 1960 | 2993 | 1203.0 (FAIL) | 821.6 (FAIL) | 3.6 (pass) |
| Compare of shares | 1 | 1962 | 3527 | 3.2 (pass) | 3.5 (pass) | 3.2 (pass) |
| Compare of shares | 2 | 1960 | 4163 | 3.4 (pass) | 3.5 (pass) | 3.6 (pass) |
| Compare of shares | 3 | 1962 | 4800 | 3.9 (pass) | 3.6 (pass) | 3.6 (pass) |
| Compare of shares | 4 | 1962 | 5453 | 3.4 (pass) | 3.5 (pass) | 3.4 (pass) |
| Compare of shares | 5 | 1960 | 6074 | 3.3 (pass) | 3.5 (pass) | 3.6 (pass) |
| Message decode | 0 (plain C, the first version) | 2992 | 2999 | 29.9 (FAIL) | 18.8 (FAIL) | 3.3 (pass) |
| Message decode | 0a (assembly, no constant write) | 1960 | 2602 | 19.0 (FAIL) | 16.9 (FAIL) | 3.1 (pass) |
| Message decode | 1 | 1962 | 3799 | 3.4 (pass) | 3.9 (pass) | 3.9 (pass) |
| Message decode | 2 | 1960 | 4968 | 3.7 (pass) | 3.8 (pass) | 3.6 (pass) |
| Message decode | 3 | 1962 | 6863 | 3.8 (pass) | 3.9 (pass) | 3.8 (pass) |

And with the assembly routines but **no** constant write at all (`-DMASK_SEP=0 -DMASK_ASM`, tag `k0a`): the compare of shares has
|t| 1,203 (sigma 0) and 822 (sigma 5) and the decode 19.0 (sigma 0) and 16.9 (sigma 5) in the toggle model, so the assembly alone does not remove the leak: the constant writes do.
**One write is the minimum, and it is enough** in the model: both windows pass at sigma 5 and at sigma 0. More writes pass too
and cost cycles; the default is one (`MASK_SEP=1`), and `MASK_SEP=2` is there if a margin is wanted (+155,798 cycles per Decaps,
7.0%). The structural argument would want two where a block writes a destination it has not itself cleared (the cleared
register is written back three instructions after the clear, and a forwarded operand is read stale at decode); the model does not
show that to matter in these routines, and I did not look for a case where it does.

An earlier, wrong reading is worth recording because it shows how a harness can mislead. With the first harness the compare at
one write showed one point above 4.5, at the last cycle of the window, in the control columns, and the pipeline trace of the
C-level five-write experiment showed one class's windows 13 to 26 cycles longer than the other's: a miss in the instruction cache at
the start of the window for one class only. The cause was the input preparation, which branched on the class (`cls ? ... : ...`)
and so left a different set of instruction lines and predictor entries behind for each class. The preparation is branch-free now,
and both effects are gone (the compare at one write passes; the C-level windows have equal length). The I-cache miss was traced
in the C-level experiment; the last-cycle point of the compare at one write vanished with the same change and I did not trace it
separately. **A class-dependent timing difference in a harness is a leak of the harness**, but the t-test sees it exactly as it
would see one in the code.

**What the sigma sweep says about the placeholder.** All results are at sigma 5, and the sweep over sigma is in each JSON.
For the separated code the noiseless value is the one to look at: it is the model's own residual, with no noise to hide it,
and it is below 4.5 for both windows.

**The weight-model failures reported earlier came from the harness, not the masked code.** The earlier version of this page
reported weight-model failures of the masked decode (one point, |t| 8) and of the shares-in compare windows. They were leftovers
in registers and stack words and an unshared `c'` kept in memory by the harness (the data-port wires toggle on idle cycles and the
cache returns whatever sits at the address). With the harness fixed (above), the weight model passes for the masked builds, before
and after the fix, and the unmasked and broken builds still fail it.

**Noise decides how many traces.** The table is at sigma 5. For the unmasked and unseparated builds the plot of the largest |t|
against N crosses 4.5 within a few hundred traces; the null runs stay below 4.5.

## Second order

First-order masking does not stop a second-order attack, and the model shows it. On the separated compare of shares (first order
passes), N 1,962 traces, the first 600 cycles of the window, sigma 5, all 179,700 pairs of cycles:
in the toggle model the largest first-order |t| in that window is 3.0 (no leak) while the second-order test finds |t| 31.5 (2916 pairs over 4.5 of 179700), the largest at cycles 365 and 367. In the weight model the second-order maximum is 28.9 (first order 3.3). The two shares are handled at different cycles and the product of the two centred points carries the secret that neither point
has alone: that is what "first order" means. The cost of the second-order attack here is small (about 2,000 traces and a window known to
the attacker); with real noise and unknown share positions it would be higher, and this demonstration does not measure that.
`doc/leakage/order2_compare_shares_hd.png` is the picture.

## A small hardware aid?

The brief asks whether a small extension would be worth it. The model gives numbers for what the software separation costs
(`SEP=<n> MASKED=1 tests/bench/run_ct.sh`, Decaps cycles, cold start):

| `MASK_SEP` | Decaps cycles | against the first version (plain C, 2,224,027) |
|---|---|---|
| 0 (plain C, the first version) | 2,224,027 | |
| 1 (shipped) | 2,222,757 | -1,270 (-0.1%) |
| 2 | 2,378,555 | +154,528 (+6.9%) |
| 3 | 2,681,188 | +457,161 (+20.6%) |
| 5 | 3,214,179 | +990,152 (+44.5%) |

**The shipped separation costs nothing measurable**, so there is no cycle saving for an aid to claim at one write: an
instruction that cleared the stage registers in one cycle would replace one constant write by one instruction. What an aid could
buy is robustness, with no cycle number to attach: **Proposal only; nothing is implemented, and none of the following has been run in RTL.**

1. *Gate the register read ports* so an instruction reads only the registers it uses. This removes mechanism 4 (an immediate
   field naming a share register, which caught `not` and cost an afternoon) and with it the rule about which registers the
   assembly may use. A small change in the decode stage.
2. *Write-through in the register-file read* (a value written in the cycle of the read is seen by it), or apply the forwarding before
   the operand register. This removes the stale read, mechanism 2, and with it the cleared-before-written rule and its three
   instruction lead time. The expectation, not shown, is that nothing else changes for the shipped one-write separation.
3. *An instruction that zeroes the stage registers* (one cycle). At the shipped `MASK_SEP=1` it saves nothing; at `MASK_SEP=2` it
   would save the second write, about 156,000 cycles per Decaps (7% of it).

The honest ranking from the numbers: (1) and (2) are about robustness, which is what failed in the first version; (3) buys nothing
here. The larger lesson is about code size, not instructions: the first assembly decode was straight-line code of several KB
and cost 4.0 million cycles per Decaps at five writes, against 3.2 million once the carry chains were one subroutine, because the
2 KB instruction cache refilled the routine on every coefficient; no isolating instruction would have changed that. Measuring
(1) and (2) would need the core changed in the same model, which needs a heavy slot and a Verilator rebuild.

## What the results mean for the design

* **Software masking on this pipeline is not first-order safe as written in C.** The shares must not follow each other through
  a pipeline register or the write-back path, nor meet a stale or incidentally read register, and a compiler does not know
  that. With the share operations in assembly and the rules of `doc/masked_mlkem.md` the model passes.
* **The fix is fragile.** It depends on this pipeline's forwarding, register-file and read-port behaviour, on the cache's
  old-line-on-store behaviour, and on nothing in the callers leaving unshared values in registers or stack words. **Any change to
  the compiler, the flags, the assembly, or the core needs this assessment run again.**
* The recombination of `m'` before the hashes, and the unshared re-encryption, remain as `doc/masked_mlkem.md` states: this
  assessment does not cover them, and the compare as built (`c'` unshared) fails in the model by construction.

## Reproduce

```
. ~/.local/opt/verilator-5048/env.sh                  # Verilator 5.048 (a heavy job: take a slot first)
SEP=1 tests/leakage/run_leak.sh <unmasked|masked|broken> <target 1..6> <n> <seed>     # SEP unset: the default MASK_SEP
MODE=matched|null tests/leakage/run_leak.sh ...       # bit-matched decode classes; null run
python3 tests/leakage/tvla.py selfcheck
KSEP=1 python3 tests/leakage/make_report.py 26      # all tests, doc/leakage/, site/data/leakage.json
SEP=1 tests/leakage/run_decode_check.sh             # the decode routine on the core, every x in [0, q)
SEP=1 tests/leakage/run_vectors_core.sh             # masked Decaps on the core over test vectors
```

The simulations take two to five minutes each for N of a few thousand (Verilator, a few hundred thousand cycles per second).
Files: `tests/leakage/leak_probe.vh` (the model), `leak_windows.inc` and `leak_main.c` (the windows, which include the real
`decode_bit_acc`, `compare_step`, `compare_tree` from `tests/bench/mlkem_masked.inc`), `leak_aes.c`, `gen_leak_inputs.py`,
`run_leak.sh`, `tvla.py`, `make_report.py`.

## What this does not cover

* A measurement. The board work (Red Pitaya on the board's supply, brief D9c part 2) is not done.
* Glitches, and everything a gate-level or transistor-level power model would add.
* Masked Keccak, the re-encryption, the key provisioning load, whole Decaps, and anything between windows.
* Higher orders beyond the one small second-order demonstration; EM probing; fault injection; the quality of the
  masks (here a generator seeded per trace, not the Zkr source).
* The Spike lockstep run of the separated build: Spike is not installed on the machine this was made on, so the assembly was checked
  on the core against the plain rule and the reference Decaps instead (`run_decode_check.sh`, `run_vectors_core.sh`, the D7 runs).
* Whether a pass in the model would survive on silicon (the weights, the noise and the glitches are all unknown).
