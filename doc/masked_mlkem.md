# Masked ML-KEM Decaps (first order)

Constant time (`doc/constant_time.md`) says the *cycles* of Decaps do not depend on the secret key. It says nothing
about the *power* the core draws in each of those cycles, and power does depend on the data: a register that holds a
value with more ones in it draws, very slightly, more current. This page is about the standard defence, masking, as
built for ML-KEM-512 on BRV32P: what is split, how, what it costs, and, just as important, what is not covered.

**Status.** Specified (`REQ-SEC-6` in `doc/specification.md`) before it was built. Built in simulation for the
reference C and the Xbrvdsp kernels: correctness and cycle cost are measured below. The leakage assessment
(`doc/leakage_assessment.md`, REQ-SEC-7) found that the first version, masked in the algorithm, **failed a first-order
t-test on this pipeline in the toggle model** (the shares of a value pass through the same pipeline registers one after the
other). The share operations are therefore written to keep the shares apart in the pipeline ("Why pipelines break
masking, and the fix", below), and in the model the separated decode and compare pass. Everything about leakage here is a
**simulation of a Hamming-distance model with placeholder noise**, not a measurement on the board, and glitches are not
modelled: "masked in the algorithm and tested in a model", not "measured secure".

## Why masking, in one picture

First-order differential power analysis (DPA) correlates the supply current, trace by trace, with a guess at one
intermediate value that depends on the secret (say a product `s[i]*u[i]` for a guessed coefficient `s[i]`, over many
ciphertexts `u`). If the guess is right the correlation is visible after enough traces.

Masking breaks the link. Write the secret `s` as two **shares**, `s = s0 + s1 (mod q)`, with `s0` uniformly random
and fresh for each operation. `s0` alone is random, so it says nothing about `s`. `s1 = s - s0` alone is also uniform
(because `s0` is). Every intermediate the program computes is then a function of *one* share, so no single value in
any register is correlated with `s`. An attacker needs the two shares *together*, which means a second-order attack
(combining two points in the trace): possible, but it costs many more traces and needs the two points' positions.
This is "first order".

Two things make it fail in practice, both measured later and not assumed away:

1. **Fresh randomness.** If `s0` repeats, or is predictable, the sharing is void. Masks here come from a small
   generator seeded on every operation from the Zkr `seed` CSR (`doc/entropy_source.md`). The entropy source has not
   yet been measured on the board, so *the strength of the masks is as strong as that source is, which is not yet
   known*.
2. **Shares meeting.** If two shares are ever in the same register, the same bus word or an operand pair on the
   forwarding path in the same cycle, the *sum* leaks as if there were no mask. A compiler can create that without
   the source showing it (it may reassociate `(a ^ r) ^ b` into `a ^ b ^ r`), and so can the pipeline itself: a register
   that holds share `a` in one cycle and share `b` in the next toggles by `a ^ b`. This is not hypothetical here: the
   first version failed the assessment for exactly this reason, and "Why pipelines break masking, and the fix" below is
   what was done. The build also has a deliberately broken variant (below) so the assessment can prove it can see the
   difference.

## What is masked here, and what is not

| Step of Decaps | Masked? | How |
|---|---|---|
| Secret key `s` (as it sits in memory) | yes | two arithmetic shares mod q, **refreshed with fresh randomness on every Decaps** |
| `w = v - NTT^-1(s o NTT(u))`: the NTT-domain product and inverse NTT | yes | linear in `s`, with `u` and `v` public: each share goes through the ordinary polynomial back end alone, `w0 = v - (s0 u)`, `w1 = -(s1 u)`. The same code for the reference C and the Xbrvdsp kernels: the extension needs no change |
| Message decode (`Compress_1` of `w`) | yes | arithmetic-to-boolean conversion, below |
| Hashes `G`, `J` (SHA3 / SHAKE) | **no** | the message `m'` is recombined (marked UNMASK POINT in the source) and hashed in the clear. Masked Keccak is a later pull request |
| Re-encryption (`c' = Enc(ek, m'; r')`) | **no** | it follows from the unmasked `m'` and `r'` |
| Re-encryption compare `c == c'` | yes, on shares | `c'` is split into boolean shares and compared through a masked AND tree; only the final one-bit result, which selects the key, is recombined. Because `c'` exists unshared upstream, **this part is ready for a masked re-encryption but is not yet protection**; it is correct and costed now so that the later step changes less |
| Centred binomial sampling (`masked_cbd`) | built and tested, **not wired in** | boolean shares of the PRF output to arithmetic shares of the coefficients (B2A). Decaps's PRF output is already unmasked at that point; the routine is for KeyGen and for the masked-Keccak Decaps |
| Providing the key (`kem_dk_share`) | **no** | once per key, `dk` is split. This single load of `s` goes through registers unmasked. A real deployment generates or stores only shares |

The honest reading: this pull request protects the **long-term key `s` during the polynomial arithmetic and the
decode**, which is where the standard first-order attacks on Decaps aim. It does **not** protect against an attacker
who can exploit the unmasked `m'` and the unmasked re-encryption. In particular a chosen-ciphertext attack that uses
the *value of `m'`* as its oracle (a plaintext-checking oracle) is open until masked Keccak lands. Higher orders,
EM probing and fault injection are not covered by anything here.

## How the pieces work

### The sharing, and why the products are free

`s` lives in the NTT domain as `K = 2` polynomials of 256 coefficients in [0, q). The shares are `s0` (uniform) and
`s1 = s - s0 mod q`. The Decaps computation is `w = v - NTT^-1(s o NTT(u))`, where `u` (from the ciphertext) and `v`
are public. The product with a *public* operand is linear, so the share structure carries straight through: the
program multiplies `s0` by `u`, then `s1` by `u`, with the same NTT and base-multiplication routines as the
unmasked build. No share is ever multiplied by another share, which is the expensive case (needing extra
randomness per multiplication). That is why the Xbrvdsp kernels need no change, and why the masked arithmetic part
costs about two unmasked ones.

Before each Decaps the shares are **refreshed**: `s0 += r`, `s1 -= r` for a fresh random `r` per coefficient.
Without this, a fixed sharing would leak `s1` coefficient by coefficient, and an attacker could then attack each
share in turn.

### Message decode: arithmetic to boolean

`Compress_1` turns each coefficient `x = (w0 + w1) mod q` into one message bit: 1 if `x` is between 833 and 2496.
That is a comparison, and comparisons live in the boolean world (XOR shares, `x = a ^ b`), not in the arithmetic
one. Converting is the hard step of masked lattice code. Here it is a masked adder followed by three masked
comparisons:

* shift one share by the public constant 833, so the bit is 1 iff `(a' + b) mod q < 1664`;
* split `a'` and `b` into boolean shares and add them with a **Kogge-Stone adder** whose AND gates are the ISW
  secure AND (`z = x & y` from shares, one fresh random word per AND, partial products added to the random word
  first so no intermediate is a function of the unshared inputs);
* with `s = a' + b` (in `[0, 2q)`), the bit is `[s < 1664] ^ [s < q] ^ [s < q + 1664]`, and each comparison with a
  public constant is one more masked carry chain on `s`.

A masked word holds up to 14 bits side by side, so one secure AND does all bit positions at once. A coefficient
costs 31 random words. The message bits come out as two byte arrays whose XOR is the message.

On the core (`MASK_SEP > 0`) this whole routine, the loads of the two arithmetic shares and the accumulation of the two
output bits included, is `decode_bit_acc`, written in assembly with its registers fixed, because the C compiler moves
and spills shares in ways the pipeline turns into leaks (below). The C text in `decode_bit` is the specification of it,
the version for the host and for `MASK_SEP=0`, and the check of it: `tests/leakage/run_decode_check.sh` runs every
`x` in [0, q) through `decode_shared` on the core.

### Fresh randomness: where it comes from, how much is used

`kem_decaps_masked` reads the Zkr `seed` CSR sixteen times (ES16 values; BIST and WAIT states are read again, DEAD
is a hard error and the operation returns without writing a key), conditions the 256 raw bits with SHA3-256, and
loads a small generator (xoshiro128**) with 128 bits of the digest. Zkr guarantees only the interface, not
uniformity, so this conditioning is the software step the entropy document asks for. xoshiro128** is a fast mask
generator, **not** a cryptographic generator; if an attacker could recover its state from leaked masks, the masking
would fall. A stronger deterministic bit generator is the upgrade path, and it costs cycles.

Random words drawn by one Decaps (the program counts them: `mask_words_used`):

| Step | Words |
|---|---|
| refresh of the shares of `s` | 512 (256 per polynomial, 2 polynomials) |
| decode: 256 coefficients x 31 words | 7,936 |
| compare: 192 words to split `c'`, 197 secure ANDs | 389 |
| **total per Decaps** | **8,837** (35 KB) |

`masked_cbd` uses 2 eta words per coefficient (12 per coefficient for eta = 3, 8 for eta = 2). The provisioning
step `kem_dk_share` draws 512 more once per key.

## Why pipelines break masking, and the fix

The leakage assessment (`doc/leakage_assessment.md`) found that the first version of this code, which is correct
masking at the algorithm level, **fails a first-order t-test on this pipeline** (the toggle, or Hamming-distance, model):
|t| 18.8 in the decode and 199.3 in the compare of shares, against 4.5. The reason is not a flaw in the masking algorithm. It
is what an in-order pipeline does to software masking, and it has five parts, each found by the test pointing at a cycle
and the pipeline trace saying what was in the stage registers then:

1. **Consecutive instructions meet in the stage registers.** Every instruction puts its operands and its result through
   the same EX, MEM and WB registers and the write-back wire. Two shares of one value handled in consecutive instructions
   make those registers go from share `a` to share `b`, and the number of toggles is `a ^ b`, the unmasked value. The
   same holds for two intermediates that XOR to something secret (the two partial products `x.a & y.b` and `x.b & y.b`
   of the secure AND XOR to `x & y.b`).
2. **A forwarded operand is first read stale.** An instruction that uses the result of one of the three instructions
   before it is read from the register file when it is decoded, where the register still holds its OLD value; the
   forwarded value arrives later. So the operand register sees the old content of the destination register, which
   meets the real operand there. A destination that held a share, or a half-finished intermediate, shows it.
3. **A register-file write toggles by old XOR new.** Writing share `b` over a register that held share `a` (the compiler
   reuses registers freely) toggles the cell by their XOR.
4. **The read ports follow the instruction's bit fields.** An `addi`, a load or a shift reads the register named by the
   low five bits of its immediate even though it does not use it, so a share register can be driven onto an operand port
   by an unrelated instruction (`xori rd, rs, -1`, which is `not`, names x31).
5. **The compiler.** It copies a pair of shares one after the other when a loop-carried pair needs a move, spills two
   shares back to back, and reuses a register that held one share for the other; and the cache returns the old content of
   a line on a store, so a stack slot that held an unshared value earlier shows it on the read-data wires.

**The fix.** The share operations (the secure AND, the shifts and XORs on shared words, the whole of the message
decode, the compare step) are blocks of assembly in `tests/bench/mlkem_masked.inc`, so that the order of the instructions
and the registers are chosen, not left to the compiler, with these rules:

* a register is **cleared** with a constant write (`li r, 0`) before it receives a share-dependent value, so what is
  written over, and what a stale read sees, is zero;
* between the handling of two different shares, or of two intermediates that XOR to something secret, there are
  `MASK_SEP` constant writes, which also push zeros through every stage register;
* the shares never sit in a register that an immediate field of any instruction in the block names (routine
  `decode_bit_acc` lists its registers);
* the block ends by clearing what it used; the decode keeps its callee-saved registers in a static area that only holds
  public values, not on the stack;
* the compiler never moves a share: `decode_bit_acc` loads the two arithmetic shares itself and accumulates the two output
  bits itself, and the compare's accumulator is updated in place.

`MASK_SEP` is the number of constant writes. The model gives the minimum: with **none** (`-DMASK_SEP=0 -DMASK_ASM`: the same
assembly, no constant write) the compare of shares has |t| 1,203 and the decode 19.0, so the assembly alone does not do it;
with **one** both pass the first-order test, at sigma 5 and without noise (|t| 3.2 and 3.4 at sigma 0: see the assessment).
The default is `MASK_SEP=1`. Two, three or more also pass and are a margin that costs cycles (table below); the structural
argument (a cleared register is written back three instructions after the clear, the stale read happens at decode) would
want two for a destination the block has not cleared itself, but the model does not show that to matter in these routines.
`-DMASK_SEP=0` builds the original, unseparated C, which is what the assessment calls "before".

**Cost.** One Decaps, cold start, Verilator model of the same RTL (`SEP=<n> MASKED=1 tests/bench/run_ct.sh`):

| `MASK_SEP` (constant writes between shares) | Decaps cycles | against unmasked (1,717,973) | against `MASK_SEP=0` |
|---|---|---|---|
| 0 (the first version: plain C, no separation) | 2,224,027 | +29.5% | |
| **1 (the default)** | **2,222,757** | **+29.4%** | **-0.1%** |
| 2 (a margin) | 2,378,555 | +38.5% | +6.9% |
| 3 | 2,681,188 | +56.1% | +20.6% |
| 4 | 2,963,009 | +72.5% | +33.2% |
| 5 | 3,214,179 | +87.1% | +44.5% |

The cycle count is the same for the valid, tampered and random ciphertexts at every `MASK_SEP` (spread 0). One write costs nothing measurable over the first version (the assembly replaces slower compiled code in places); two cost
154,528 cycles over it, 6.9% of a Decaps, (the decode window of the leakage assessment takes 2,484 cycles per coefficient against 1,500 for the C
decode) (the numbers are from the Verilator model of the same RTL, which agrees cycle for cycle with Icarus).

The cost is not mainly the constant writes. The first assembly decode was straight-line code, several KB, and the 2 KB
instruction cache refilled it on each of the 256 coefficients (cycles per retired instruction 2.1, against 1.5 for the C
version). Putting the four carry chains in one subroutine (called four times, about 300 instructions) took the Decaps from
3.40 million cycles to 2.38 million at `MASK_SEP=2`. The jump from `MASK_SEP=2` to 3 (+302,633 cycles, against +155,798
from 1 to 2) is the same effect again: the routine grows past what the cache holds.

**What this does and does not say.** It says that in the model of this pipeline, with toggles of the pipeline and
register-file registers and the data port counted equally, the separated decode and the separated compare of shares pass
a first-order t-test and that the unseparated code does not. It does not say the hardware is first-order safe: glitches
are not in the model, the weights are equal, the noise is a placeholder, nothing is measured on the board. It also fixes
nothing about the places this page already lists as not masked (the message `m'`, the hashes, the re-encryption, the
compare when `c'` arrives unshared). **Any change to the compiler, the compiler flags, the assembler macros or the core
(for instance forwarding or the register-file read) needs the assessment run again** (`tests/leakage/make_report.py`),
because each of the five mechanisms above depends on the pipeline, and the t-test is how they were found.

## The deliberately broken mask

`-DKEM_BROKEN_MASK` (`BROKEN=1` in the scripts) replaces the decode with one that **adds the two arithmetic shares
in one register** (`x = a + b mod q`) and then splits only the *output* bit. The results are correct, the result is
still shared, and a reader of the source could miss it: yet the unmasked coefficient is in a register, so the
decode leaks as an unmasked one does. This is a teaching aid for the leakage assessment (D9c, D9d): a test that
cannot tell it from the real masked build is not a test. It is **never the default**, is named in the build tag
(`_masked_broken`), and is not in any benchmark or result table except where labelled.

## Correctness

Identical results to the unmasked reference, not just plausible ones:

| Check | Result |
|---|---|
| Host (gcc), `HOST=1 MASKED=1 tests/bench/run_kem.sh`: the decode for every x in [0, q) with 4 random splits each | pass |
| Host: `masked_cbd` against `sample_cbd`, eta 2 and 3, 20 random inputs each | pass |
| Host: Decaps over NIST's ACVP ML-KEM-512 decapsulation vectors plus the model's valid, tampered, low-bit-flipped and random ciphertexts (34 vectors), 3 mask seeds each, reference C and Xbrvdsp-model builds: masked key = expected key = unmasked key | pass |
| The benchmark program with the masked Decaps, built for the host, both back ends (`kem_main.c` known-answer test) | pass |
| Simulation (Icarus), reference C, the core's own Zkr entropy source: valid ciphertext (key correct), tampered and random ones (key not K), three cases | pass (`RESULT PASS`), for the first version |
| **Separated build (`MASK_SEP=1`, the default), on the core in the Verilator model, the core's Zkr source: reference C, the seven D7 cases (valid, a low-bit flip, tampered `v`, two tampered `u`, two random ciphertexts); Xbrvdsp, valid, tampered `v` and random** | pass: the key is right for the valid ciphertext and not K for the others, in every case |
| Separated build, on the core: the decode routine (`decode_bit_acc`, RISC-V assembly, which the host cannot run) for every `x` in [0, q) with fresh random shares, twice (`tests/leakage/run_decode_check.sh`) | pass (7,168 decodes of x covering all of [0, q)) |
| Separated build, on the core: Decaps over 9 of the 24 test vectors (valid, tampered and random ciphertexts of several keys), each twice with different masks (`tests/leakage/run_vectors_core.sh`) | pass |
| Simulation, Xbrvdsp build; the whole-ML-KEM run in Spike lockstep (fixed mask stream) | run by the CI job `kem-masked` (hours of Icarus); **Spike is not installed on the machine this change was made on, so no lockstep run was made of the separated build** |
| The broken-mask build, host | correct results (it is wrong only in what leaks) |

Spike lockstep needs the same instruction and register stream on both sides, but Spike's entropy is not the core's.
So the lockstep build (`-DMASK_SEED_LOCKSTEP`) still executes the sixteen `seed` reads (the lockstep script masks
their register write) and then uses a constant instead: the masks in that build are **not random**. It checks the
code; the real-entropy run checks that the result does not depend on the masks.

To re-run the ACVP vectors: download `ML-KEM-keyGen-FIPS203` and `ML-KEM-encapDecap-FIPS203`
`internalProjection.json` from github.com/usnistgov/ACVP-Server (gen-val/json-files) into one folder and run
`ACVP_DIR=<folder> HOST=1 MASKED=1 tests/bench/run_kem.sh`.

## Cost

One ML-KEM-512 Decaps on the core (cold start, `tests/bench/run_ct.sh`, Icarus or the Verilator model; the shares already made; the
Zkr reads and the seed conditioning are inside the count):

| Build | Unmasked | Masked, first version (no separation) | Masked, shares separated (`MASK_SEP=1`, the default) | Cost of the default |
|---|---|---|---|---|
| Reference C | 1,717,973 | 2,224,027 (+29.5%) | 2,222,757 | +29.4% (1.29x) |
| Xbrvdsp kernels | 1,395,112 | 1,845,544 (+32.3%) | 1,878,826 | +34.7% (1.35x) |

The first-version figure is 1,046 cycles above the 2,222,981 the first version of this page reported on Icarus: the same code
with a slightly different `decode_shared` (an array for the two accumulators). The figures other than the 2,222,981 are from the
Verilator model of the same RTL (the cycle counts of the two simulators agree, `tests/bench/sim.sh`).

Where the extra cycles go in the reference build (first version): a second decrypt product (the NTT-domain products and inverse
NTT run once per share), the refresh and the 7,936 random words of the decode, and the sixteen entropy reads with
one SHA3-256. The unmasked parts (both hashes, the re-encryption) are unchanged. The surprise is how small the cost
is: masking only the decrypt path is cheap; masking Keccak, the expensive part in published designs, is what would
change the picture. **This is the cost of a partly masked Decaps and must not be quoted as the cost of a fully
masked one.** Separating the shares at the default costs nothing measurable on top of the first version for the reference C build (-0.06%) and 1.8% for the Xbrvdsp build (a second write would be 6.9% more for the reference C build); "Why pipelines break masking, and the
fix" has the sweep over `MASK_SEP`.

Where the custom instructions help: the Xbrvdsp kernels run the polynomial products of both shares unchanged, so
their saving carries over (above: 1,878,826 against 2,222,757). A small extension (a register-clearing or share-isolating
instruction, gated read ports, a write-through register-file read) is **not** added; the leakage assessment
(`doc/leakage_assessment.md`, "A small hardware aid?") says what the model suggests each would buy, as a proposal.

## Constant time kept (D7)

The D7 test on the masked build: `SIM=verilator MASKED=1 tests/bench/run_ct.sh ref` (the seven cases: valid, a low-bit
flip, a tampered `v`, two tampered `u`, two random ciphertexts), with the core's real entropy source: **2,222,757 cycles in
every case, spread 0** (reference C, `MASK_SEP=1`; 1,878,826 for the Xbrvdsp build, three cases, spread 0; the first
version had 2,222,981 on Icarus, spread 0). Nothing in the masked code branches on shares, mask or compare result (the assembly
routines have no data-dependent branch; their only jumps are the four calls and returns of the carry-chain subroutine); the
random-word count is fixed, there is no rejection loop (the masks use a multiply-high), and the entropy reads depend on the
source, not on the key. A real source's waiting time is independent of the secret but is not constant: on a board the count
includes the wait for entropy.

## What this does not cover

* Masked Keccak and re-encryption: the message `m'`, the keys `K'` and `J(z || c)` and the re-encryption are
  unmasked (a later pull request). Until then the plaintext-checking-oracle style of attack on `m'` is open.
* First-order security is **not measured on the board**. In a simulation of this pipeline (`doc/leakage_assessment.md`) the
  first version leaked through shared registers, forwarding and the bus, the separated version passes the test at the
  placeholder noise and without noise, and `-DKEM_BROKEN_MASK` exists so that test can be shown to fail. Glitches are not
  modelled, the noise is a placeholder, and the fix depends on this pipeline, this compiler and callers that leave no
  unshared value in a register or stack word.
* Higher-order attacks, EM probing, fault injection, and an attacker who controls the entropy source or the supply.
* The strength of the masks: the generator is xoshiro128** seeded from a source not yet measured on the board.
* The key provisioning load of `s` (once per key).
