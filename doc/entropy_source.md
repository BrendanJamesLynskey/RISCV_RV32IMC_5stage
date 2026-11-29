# The entropy source: the Zkr `seed` CSR

BRV32P has a hardware entropy source behind the ratified RISC-V Zkr `seed` CSR (address 0x015). This page explains
what Zkr promises, what it leaves to software, why a ring-oscillator source is harder on an FPGA than it looks, how
each part was tested, and what the board measurement still has to show. It is the first stage of the power-analysis
work: masking (a later stage) needs fresh random numbers, and this is where they start.

**Status.** Specified (`REQ-SEC-5` in `doc/specification.md`) before it was built. Built and tested in simulation
against a behavioural noise model that has no entropy. The ring-oscillator source is written but has not run on a
board, so **no entropy figure exists yet**: every claim about the quality of the bits waits for that measurement.

## What Zkr guarantees, and what it leaves to software

Software reads `seed` and gets 32 bits: the top two (OPST) say what state the source is in, the low 16 carry entropy.

| OPST | State | Meaning | Bits 15:0 |
|------|-------|---------|-----------|
| 00 | BIST | Built-in self-test running (here: the first 1024 raw samples go through the health tests) | 0 |
| 01 | WAIT | Healthy, but 16 new bits are not ready yet; read again | 0 |
| 10 | ES16 | 16 bits of entropy | the bits |
| 11 | DEAD | Unrecoverable failure; only a reset leaves it | 0 |

Bits 29:16 are reserved and read 0. Reading ES16 **consumes** it: the next read is WAIT until 16 more bits exist, so
the same bits are never handed out twice.

Zkr guarantees the interface: the states, that a value is given once, and that a failed source says DEAD instead of
giving bad bits. It does **not** guarantee the bits are uniform or independent. The bits are raw noise-source output
with a claim of entropy, not random numbers. Software must **condition** them (hash many ES16 reads, for example into
a seed for a deterministic random bit generator, per NIST SP 800-90A/C) before using them as keys or masks, and must
treat DEAD as a hard error rather than retrying forever. The hardware does not hash, because a conditioner you cannot
see is a place to hide a weak source.

### Access rules: what is and is not implemented

The ratified spec says: `seed` must be accessed with a write, and the written value is ignored.

Implemented:
- `seed` at 0x015 reads the source; a read that completes consumes an ES16 value.
- A read-only access traps as an **illegal instruction** (mcause 2) with no CSR access and no register write:
  CSRRS or CSRRC with rs1 = x0, and CSRRSI or CSRRCI with a zero immediate. Writing rd = x0 does not change that.
  Accesses that write do not trap: CSRRW, CSRRWI, and CSRRS/CSRRC with rs1 != x0 or a nonzero immediate.
- The written value is ignored (no port carries it to the source).

Not implemented, because the core has only machine mode: `mseccfg` and its `USEED`/`SSEED` bits, which decide whether
user and supervisor code may read `seed`. With no U or S mode there is nothing for them to guard. A core that adds
those modes must add the check; until then the CSR is machine-mode only. Also: `mtval` of the illegal-instruction
trap is 0, as for every illegal instruction on this core (not the instruction bits).

## The source

`rtl/periph/zkr_entropy.v` wraps a raw bit source, the health tests, a small pool that XORs `FOLD` (4) raw samples into
each of the 16 bits, and the state machine. The fold is only a cheap way to raise the entropy per output bit if the raw
bits are biased; it is not a conditioner and does not make a weak source strong.

**Sources** (chosen at build time):
- `rtl/periph/zkr_ro_source.v`, the FPGA source, used with ``define BRV32P_ENTROPY_RO``: eight free-running rings of
  3, 5, 7, ... 17 inverters (each a combinational loop of LUTs), XORed and sampled by the system clock through two
  flip-flops. The entropy is the phase jitter the rings accumulate between samples.
- `rtl/periph/zkr_noise_model.v`, the default, **a simulation model and not an entropy source**: a deterministic
  xorshift generator thresholded to a biased coin (P(1) = 0.547). A build without `BRV32P_ENTROPY_RO` uses it, so it
  is made **fail-safe in synthesis**: under `SYNTHESIS` its raw output is stuck at 1, the repetition-count test trips
  during BIST, and `seed` reads DEAD. A hardware build that forgets the define therefore gives no entropy at all,
  never a predictable sequence presented as entropy (the out-of-context Vivado runs are such builds: their area and
  timing exclude the ring oscillators). It has a fault injection (`+zkr_stuck_at=N`: from raw sample N on
  it outputs 1) so the tests can kill the source.

**Health tests** (`zkr_health.v`), on the raw samples before folding, as NIST SP 800-90B describes them:
- *Repetition count*: 41 identical samples in a row fail. A source that sticks at 0 or 1 is caught in 41 samples.
- *Adaptive proportion*: in a window of 1024 samples, if 793 or more equal the window's first sample, fail. This
  catches a heavily biased source.

Both cutoffs are for a false-alarm rate of 2^-20 per test and an **assumed** min-entropy of 0.5 bit per raw sample
(RCT: 1 + ceil(20/H) = 41; APT: 1 + the 1 - 2^-20 quantile of Binomial(1024, 2^-H) = 793, computed exactly). The 0.5
is a guess to be replaced by the measurement. Any failure at any time makes the state DEAD, held until reset.
These tests catch a source that has died or is grossly biased. They cannot see a source that looks random but is
predictable: a ring pair locked in a slow pattern passes both.

## Why ring oscillators can fail on FPGAs

A ring of an odd number of inverters oscillates at a rate set by the gate delays, and the tiny timing noise
(jitter) in each edge is the entropy. On an FPGA this goes wrong in several ways, all of which the health tests
only partly see:
- **Locking.** Rings routed close together couple through the supply and the routing and pull each other onto a
  common frequency, so their phases stop drifting apart and the XOR of them becomes periodic. Different lengths help
  but do not prevent it.
- **Supply and clock coupling.** The core's own switching noise modulates the rings. If the sampled bit follows the
  supply ripple (a buck converter's switching, a software loop) the "randomness" is that ripple, which an attacker
  who can influence the supply also controls.
- **Deterministic jitter.** Not all timing variation is thermal noise; some is predictable. Only thermal-like noise
  counts as entropy, and a measurement of raw bits cannot tell the two apart without a model of the oscillators.
- **Toolchain.** Synthesis must keep the loops (they look like errors), and place-and-route decides how close the
  rings sit. The result differs per device and per build, so it must be re-measured whenever the design changes.
- **Sampling too fast.** Sampling every few clocks takes less jitter accumulation than one ring period needs for a
  random phase; the sample divider (64 in `zkr_ro_source.v`) is a parameter to tune by measurement.

## How it was tested

| Check | Result |
|-------|--------|
| `tests/run_zkr_tests.sh` (Icarus), normal flow | BIST for 1024 samples (4096 clocks), then WAIT and ES16; six ES16 values in 5629 cycles; reading ES16 gives WAIT at once; reserved and non-ES16 bits 0; never DEAD |
| same, the health tests alone | 40 identical samples pass, the 41st trips the RCT and the flag is held; an alternating stream trips nothing; an 80 % biased stream trips the APT and not the RCT |
| same, source stuck from sample 300 (inside BIST) | DEAD after 1359 cycles; holds for 20,000 cycles with reads; a reset gives BIST again |
| same, source stuck from sample 2000 (after start-up) | DEAD after 8152 cycles; holds; reset clears it |
| `tests/directed/zkr_seed.S` on the core | first read BIST; ES16 appears; a read consumes it (next read is WAIT); sixteen values not all equal; a write value is ignored; the four read-only forms trap with mcause 2 and leave rd alone; the forms that write do not trap |
| `tests/directed/zkr_dead.S` with `+zkr_stuck_at=1500` on the core | ES16 seen first, then DEAD, and DEAD for 20,000 further reads |
| `tests/directed/zkr_lockstep.S` | in lockstep with Spike (with Zkr): the seed accesses and the four traps match instruction for instruction; `tests/isa/lockstep.py` masks the register write of every `seed` access like it masks the counters, since the values differ by design |
| SVA proofs, `tests/formal/run_sva.sh zkr` (sby, k-induction with `smtbmc boolector`, unbounded) with a completely free raw source, free CSR access and a free instruction word | DEAD is sticky until reset; entropy bits are 0 outside ES16 and reserved bits 0; ES16 never appears before BIST ends, and a read ES16 is gone; a health failure leads to DEAD and is held; the decoder makes exactly the read-only forms illegal; the CSR file returns the source value at 0x015 and asserts the read-complete strobe exactly then |

Limits of these: they test the logic against a model, not the physics. The proofs say DEAD stays until reset because
the health flags are themselves held until reset (a mutation that drops the explicit hold in `dead` still passes for
that reason; a mutation of the decoder rule fails the proof). Spike has its own entropy source, so lockstep checks
the instruction stream and traps, not values. The polling tests are not run in lockstep because their loop counts
differ from Spike's.

## What the board measurement will need

Nothing here has run on a board. When it does (after the board ladder passes, run by the owner):
1. A build with ``define BRV32P_ENTROPY_RO`` and a debug path that streams **raw** samples (before folding and before
   the health tests) out over the UART, many millions of bits, with the sample divider as a variable.
2. The standard offline estimators on that data: the NIST SP 800-90B min-entropy estimators (most common value,
   collision, Markov, compression, and the rest; the reported min-entropy is the smallest), run on the raw bits and on the folded
   bits, reported per bit with the confidence caveats of the tests.
3. Repeats: several builds (the placement changes the answer), temperatures if possible, with the core idle and with
   it busy, to see supply coupling; a run with the board's supply deliberately disturbed (for example a switching
   load) to see whether the bits follow it. Say plainly if the rings lock or follow the supply.
4. Replace the assumed 0.5 bit per sample in the health-test cutoffs with the measured figure (with a margin), and
   decide whether `FOLD` must rise.
5. The report states min-entropy per raw bit as measured, with N bits and the estimator list; a result that fails the
   estimators is a result, not a reason to quote the model.

## What this does not cover

No entropy claim at all until step 2 above. No conditioner or random bit generator in hardware or software yet: the
masked ML-KEM stage will need a small generator seeded from `seed`. No protection against an attacker who controls
the supply or the clock, no physical-attack analysis of the source, no `mseccfg`, and no fault injection other than
the stuck-source test.
