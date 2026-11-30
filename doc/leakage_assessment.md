# Leakage assessment of the masked ML-KEM Decaps (simulated)

`doc/masked_mlkem.md` splits the secret key into shares so that no single register holds it. Whether that works on
this pipeline is a question about *power*, not about the algorithm. This page is the first answer: a fixed-versus-random
t-test (TVLA) on **simulated** power traces, made from the RTL's own register activity.

**Status.** Simulated only (`REQ-SEC-7` in `doc/specification.md`, "partly met"). Every number and plot here is
labelled *simulated, Hamming-distance model* (or *weight model*). Nothing is measured on the board: the noise level is
a **placeholder** until the D9-pre sensor and D9c board captures calibrate it, so the traces-needed figures below say
what the model's noise implies, not what a real attacker would need.

## Headline

* The test can fail: the unmasked builds and the deliberately broken-mask build fail it, by a wide margin.
* The masked build, as built, **also fails it** in the toggle (Hamming-distance) model. The cause was found and shown
  for the compare and for the decode output: the two shares of a value are written back in **consecutive cycles**, so
  the toggle count between them is `share_a XOR share_b`, the unmasked value. This is transition leakage in the
  pipeline's EX/MEM/WB registers and the register-file write wire. It is not a flaw of the masking algorithm; it is
  what an in-order pipeline does to software masking.
* Keeping the shares at least a pipeline apart (five constant writes between uses of different shares, an experiment
  in `tests/leakage/leak_windows.inc`) takes the compare from |t| 197 to 4.9 in the toggle model at sigma 5, at twice
  the window length: a pass **at that noise level**. Without noise a small residual (|t| 22) remains, in the data-port
  column, and it may come from the harness (below). One constant write between the shares is not enough (|t| 22 at
  sigma 5, 98 points over 4.5).
* In the weight model (value leakage: number of ones) the masked decode fails at one cycle only (|t| 8) and the broken
  mask fails clearly (30), so the test tells the two apart. The weight-model failures of the shares-in compare windows
  come from the data-port wires, not from the code (see the results); those windows were simulated before the harness
  fix and are marked as such.
* This is a statement about a model. The point it supports is the one the brief suspected: **a masked program on a
  pipeline can leak through a path the source does not show**, and the natural fix is architectural (a share-isolating
  instruction or separate operand paths), not more software.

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
the tables also show the sweep over sigma.

### Limits of the model

* It is a **count of register and wire activity at the RTL**. No glitches, no clock tree, no gate-level or routing
  capacitance, no SRAM array activity, no power-supply network, no ADC. Real current is a weighted, filtered sum
  of these and more; the weights are all 1 here.
* **Equal weights** make the pipeline's wide registers count as much as a single wire; a real chip does not.
* The **data port counts idle-cycle values** too (the wires toggle on non-memory instructions in this RTL), which a
  gated design might not.
* **Noise is Gaussian and white, sigma a placeholder.** Real noise is coloured (switching of the buck converter) and
  has structure; there is no jitter or misalignment model.
* **Short windows from a warm core.** Every trace starts with caches and predictor in the state the previous trace
  left them (the first 8 traces of each run are dropped). A few traces per run (about 3%, at a fixed period of the
  trace index, unrelated to the class) are 13 cycles longer from a cache-line refill of the harness's input table;
  they cannot be aligned by cycle count and are dropped (the count is in each result).
* **The model sees only what the simulation executes**: the compiled code with this compiler's register allocation
  and scheduling at `-O2`. A different compiler or flags could move a leak.
* The windows are short pieces of Decaps (below), not a whole Decaps: leakage between windows is not covered.

## The windows and the classes

| Window | What it runs | Fixed class | Random class |
|---|---|---|---|
| Message decode | two coefficients through `decode_bit` (masked), the unmasked `Compress_1`, or the broken-mask decode; the shares are fresh and random for every trace | `x = 1234` for both | `x` uniform in `[0, q)` |
| Decode, bit-matched | the same, with the random class limited to `[833, 2496]` so the decoded bit is the same in both classes | as above | as above |
| Compare, as built | `compare_masked` over the whole 768-byte ciphertext; `c'` arrives unshared, as it does in Decaps today | `c' = c` | `c'` uniform |
| Compare of shares | the same loop and AND tree over 48 words, with `c'` already split into boolean shares (what a masked re-encryption would hand over) | `c' = c` | `c'` uniform |
| Compare, separated (experiment) | the same with one, or with five, constant writes between uses of different shares | as above | as above |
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
| Message decode, unmasked | unmasked | 3992 (2015 / 1977) | 93 | 75.3 (FAIL) | 57.6 (FAIL) | 72.4 (FAIL) |
| Message decode, masked | masked | 5992 (3019 / 2973) | 3065 | 26.6 (FAIL) | 8.3 (FAIL) | 23.4 (FAIL) |
| Message decode, broken mask | broken | 3992 (2015 / 1977) | 115 | 32.8 (FAIL) | 30.4 (FAIL) | 31.6 (FAIL) |
| Decode, unmasked, bit-matched classes | unmasked | 3992 (2015 / 1977) | 93 | 83.3 (FAIL) | 58.9 (FAIL) | 82.4 (FAIL) |
| Decode, masked, bit-matched classes | masked | 5992 (3019 / 2973) | 3065 | 23.8 (FAIL) | 8.2 (FAIL) | 17.2 (FAIL) |
| Decode, broken mask, bit-matched classes | broken | 3992 (2015 / 1977) | 115 | 33.8 (FAIL) | 17.4 (FAIL) | 34.9 (FAIL) |
| Re-encryption compare, unmasked | unmasked | 978 (508 / 470) | 5398 | 100.0 (FAIL) | 111.9 (FAIL) | 168.6 (FAIL) |
| Re-encryption compare, masked (c' arrives unshared) | masked | 484 (248 / 236) | 19164 | 102.0 (FAIL) | 27.7 (FAIL) | 63.6 (FAIL) |
| Compare of shares (c' arrives shared) | masked | 1932 (985 / 947) | 1806 | 196.6 (FAIL) | 13.8 (FAIL) | 117.2 (FAIL) |
| Compare of shares, shares kept apart by one constant write (experiment) | masked | 1932 (985 / 947) | 2068 | 22.5 (FAIL) | 10.5 (FAIL) | 13.4 (FAIL) |
| Compare of shares, five constant writes between shares (experiment) | masked | 1932 (985 / 947) | 3814 | 4.9 (pass) | 12.5 (FAIL) | 12.5 (FAIL) |
| Null run: masked decode, identical inputs, random labels | masked | 2992 (1459 / 1533) | 3065 | 4.7 (pass) | 4.7 (pass) | 4.5 (pass) |
| AES-128 first round, Zkne, unmasked | unmasked | 5992 (3019 / 2973) | 55 | 160.0 (FAIL) | 70.4 (FAIL) | 127.4 (FAIL) |

All of these are simulated; N is the number of traces used (after the dropped ones), cycles the window length, sigma 5.
"FAIL" means a point above 4.5 that is confirmed in both halves. The plots are `doc/leakage/<name>_<model>.png`, the
numbers `doc/leakage/<name>.json` (including the largest |t| against traces used, the largest |t| by column, and the
sweep over sigma).

### Reading the table

**Unmasked and broken mask fail, as they must.** The unmasked decode, compare and AES round, and the deliberately
broken-mask decode, all fail by a wide margin in every model (largest |t| 75, 100, 160 and 33 in the toggle model).
The broken mask adds the two shares in one register; in the weight model it fails clearly (30) and the correct masked
decode does not (8, a single cycle), so the test **can tell the broken mask from the real one in the value model**,
and at sigma 50 the masked decode passes (largest |t| 4.0) while the broken one still fails (12.2).

**The masked build fails in the toggle model, and the cause is shown.** The masked decode (|t| 27, 215 points over
4.5), the compare as built (102) and the compare of shares (197) fail. The same cycle-by-cycle mapping from the
pipeline trace, on the compare of shares, finds the leaking cycles: the two instructions writing the two shares of
the running AND result are back to back (`xor t3,a5,a4` then `xor s1,a6,a0` in the loop), and in the fixed class the
two write-back values XOR to `0xFFFFFFFF` in every trace, the unmasked equality word (`a7d3e8d9 xor 582c1726`, then
`1485aa4a xor eb7a55b5`). On the masked decode, at the cycles where the two output shares of the first coefficient
are written (rd 10 then rd 11), the XOR of the two values is the decoded bit. In both cases the pipeline register or
write-back wire goes from share A to share B and the toggle count is share A XOR share B. Not every one of the 215
decode points was traced: the rest are consistent with the same mechanism (several shares of a value in neighbouring
pipeline stages), not proved.

**A constant write between the shares helps, but not enough; five do.** With one constant write between the two shares
the compare of shares falls from 197 to 22 (still 98 points over 4.5). The operand registers, which pair a share of
`x` and a share of `y` in one instruction and the neighbouring instruction's other shares, still combine them. With
five constant writes (a pipeline depth) between uses of different shares and every operand pinned with an empty
asm just before its use, the toggle model gives largest |t| 4.9 at one cycle, not confirmed in the second half: a pass
at sigma 5 and N 1932. **At sigma 0 (no noise) the largest |t| is 22 and at sigma 2 it is 9**: a small residual
leak remains and the noise hides it. That residual sits in the data-port column (`bus` 6.8, `hw_bus` 13.6 at sigma 5),
not in the pipeline or register-file columns (about 4), and the next paragraph says why that column is suspect. The
window is 3,814 cycles against 1,806 (2.1 times).

**The weight-model failures of the shares-in compare windows come from the harness, not the masked code.** The shares-in
windows (and the compare as built, where it is inherent) kept the unshared `c'` in memory (the harness built the shares
from it). The data-port wires toggle on every cycle, including cycles with no memory access, where the address is
whatever the ALU produced, and the cache returns whatever sits there: so the unshared `c'` appears in the `hw_bus`
column (|t| 12 to 14), and with the bus column left out the five-write compare passes both models (|t| 3.5 and 0
points over 4.5; the weight model on the pipeline and register-file columns, and the toggle model on the pipeline and
register-file columns). The harness has been changed so that the shares-in windows never hold `c'` unshared (it takes effect in the
next simulation run; those windows were not re-simulated before this page was written, because the machine was loaded:
they are marked in the table by the figures above and **must be read as the pre-fix harness**). The compare as built keeps `c'` unshared in
memory by design, and it fails in every model for that reason as well as the transitions.

**The masked decode in the weight model** has one point over 4.5 (|t| 8.3, cycle 30, near the start of the window):
the loads of the two arithmetic shares of the coefficient, which sit in neighbouring pipeline stages, so their weights add
and the sum depends on the coefficient. Bit-matched classes (the decoded bit identical in both) give the same
picture (toggle 24, weight 8.2), so the decode leaks the coefficient and not only the message bit.

**Noise decides how many traces.** The table is at sigma 5. In the toggle model the masked decode needs few traces at
sigma 5 (the plot of the largest |t| against N crosses 4.5 at about 250 traces) and still fails at sigma 100 (4.6 with
5,992 traces, rising with N); the null run, with the same code and no class difference, stays at 4.7 or below (one
unconfirmed point of 4.7 in 2,992 traces and 3,065 points) at every sigma: the harness makes no difference between labels.

## Second order

Method check on the build that passes first order: the five-write compare, N 2000 traces (1932 after the dropped ones),
the first 600 cycles of the window, sigma 5, all 179,700 pairs of cycles. In the toggle model the largest first-order |t|
in that window is 3.5 (no leak) while the second-order test finds |t| 26.0 (1,516 pairs over 4.5), the largest at cycles
476 and 534. The two shares are handled at different cycles and the product of the two centred points carries the
secret that neither point has alone: that is what "first order" means. In the weight model the second-order maximum is 27.0
(first-order 13.3, harness-affected as above). The cost of the second-order attack here is small
(2,000 traces and a window known to the attacker); with real noise and unknown share positions it would be higher, and
this demonstration does not measure that. `doc/leakage/order2_compare_isolated5_hd.png` is the picture.

## What the results mean for the design

* **Software masking on this pipeline is not first-order safe against transition leakage as written.** The shares
  must not follow each other through a pipeline register or the write-back path. Separating them by a pipeline depth
  works in the model, but costs about 2x in the compare window and needs the compiler held in place with empty asm
  statements: fragile.
* The brief asks whether a small extension is worth it. This is the evidence to weigh: a **share-isolating
  instruction or operand path** (a write that clears the stage registers, or per-share data paths) would make the
  separation the hardware's job. Not added here; measure with the board first.
* Whatever is done, **the masked decode and compare as written should be assessed again after any compiler change.**
* The recombination of `m'` before the hashes, and the unshared re-encryption, remain as `doc/masked_mlkem.md`
  states: this assessment does not cover them.

## Reproduce

```
. ~/.local/opt/verilator-5048/env.sh                  # Verilator 5.048 (a heavy job: take a slot first)
tests/leakage/run_leak.sh <unmasked|masked|broken> <target 1..6> <n> <seed>
python3 tests/leakage/tvla.py selfcheck
python3 tests/leakage/make_report.py 20               # all tests, doc/leakage/, site/data/leakage.json
```

The simulations took about three minutes each for N of a few thousand (Verilator, a few hundred thousand cycles per
second). Files: `tests/leakage/leak_probe.vh` (the model), `leak_windows.inc` and `leak_main.c` (the windows, which
include the real `decode_bit`, `compare_masked` and `sec_and` from `tests/bench/mlkem_masked.inc`), `leak_aes.c`,
`gen_leak_inputs.py`, `run_leak.sh`, `tvla.py`, `make_report.py`.

## What this does not cover

* A measurement. The board work (Red Pitaya on the board's supply, brief D9c part 2) is not done.
* Masked Keccak, the re-encryption, the key provisioning load, whole Decaps, and anything between windows.
* Higher orders beyond the one small second-order demonstration; EM probing; fault injection; the quality of the
  masks (here a generator seeded per trace, not the Zkr source).
* Whether a pass in the model would survive on silicon (the weights, the noise and the glitches are all unknown).
