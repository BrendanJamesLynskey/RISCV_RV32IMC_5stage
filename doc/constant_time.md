# Is ML-KEM Decaps constant-time on this core?

ML-KEM's Decaps takes a ciphertext, which an attacker chooses, and a secret key. If the time it takes depended on
whether the ciphertext was valid, or on where it was wrong, an attacker could learn about the secret key by timing
it. This part measures the cycles of one ML-KEM-512 Decaps on BRV32P for a valid ciphertext and for
tampered ones (which Decaps must reject without telling): in simulation for the reference C and for the build with the Xbrvdsp
kernels, and **on the board** (1 Dec 2026) for the Xbrvdsp build only. It also finds one place where the reference C was *not* constant-time, fixes it, and keeps a deliberately
leaky compare, a teaching aid and never the default, to show what a leak looks like in these measurements.

| Step | What | Status |
|---|---|---|
| 1 | One Decaps per simulation (`tests/bench/ct_main.c`, `run_ct.sh`), cycles from the testbench's `+marks=` | **done** |
| 2 | Valid and tampered ciphertexts, reference C and Xbrvdsp: equal cycles | **done** |
| 3 | A branch on secret noise found in `sample_cbd` and removed | **done** |
| 4 | The leaky compare (`-DKEM_LEAKY_COMPARE`): cycles depend on the mismatch position | **done** |
| 5 | Warm-start pair, a Spike lockstep check, a plot, a CI job | **done** (one lockstep case) |
| 6 | The same comparison on the board, reading `mcycle` (the KEM board program's own timing, not the `ct_main.c` hook) | **done** for the Xbrvdsp build, 6 keys, one tampered byte each; not done for the reference C ([below](#on-the-board-1-dec-2026)) |

## What makes Decaps constant-time

Decaps (FIPS 203, algorithm 18) decrypts to a message m', re-encrypts it to c', and returns the real key K' if
c' = c, otherwise the rejection key J(z || c). Which of the two is returned is a function of the secret key and of
the ciphertext, so it must not show in the time. The steps:

1. **No branch on the comparison.** `kem_decaps` ORs the byte differences of c and c' together (`diff |= c[i] ^ c2[i]`)
   over the whole ciphertext, with no early exit, then turns `diff` into a mask that is 0xFF if anything differed.
2. **A conditional move, not an `if`.** The key is `g[i] ^ (mask & (g[i] ^ kbar[i]))`: both keys are always
   computed (the J hash runs on every Decaps, valid or not), and the mask picks one without a branch.
3. **No secret-dependent address, by design.** (Not audited exhaustively; the measurement is the check.) Nothing is meant to index a table by a secret value: the NTT twiddle factors are read in
   a fixed order, the Keccak state is addressed by loop counters, and compression and the noise sampler work on
   values, not on addresses.
4. **The modular arithmetic has fixed timing.** In the Xbrvdsp build the NTT butterflies are `ctadd2` and `ctsub2`
   and the products `mqmul2`/`gsmul2` ([lattice_crypto.md](lattice_crypto.md)): each takes the same cycles whatever
   its operands, with no conditional subtraction as a branch. The reference C does the same arithmetic in C; no branch
   on its operands is left after the `sample_cbd` fix (step 5). The core's multiplier and its 32-step divider do not take operand-dependent cycles.
5. **No secret-dependent branch anywhere else.** This is the step that failed once (next section). It is checked
   by measurement, not by reading the source.

## The `sample_cbd` story

The first measurement of the reference C, over ciphertexts that change the recovered message m' (a low-bit flip
does not: it stays within the decryption noise, so every internal value equals the valid case's and it proves little;
`tests/bench/ct_cases.py` checks which cases change m'), did **not** give equal cycles: the counts spread over
**169 cycles** (1,755,308 to 1,755,477), six distinct values for seven cases
([data](data/ct_ref_branchy_prefix.txt)). Nothing in the compare was responsible. The cause was the noise sampler:
the reference C wrote the centred binomial sample as

    f[i] = x >= y ? x - y : x + Q - y;

and GCC at -O2 compiled that ternary to a `bgeu` on `x` and `y`, which come from the secret noise. A mispredicted
branch costs cycles on this core, so the Decaps time carried a little of the noise. The spread is small (169 of 1.7 million
cycles), but the source of it is a secret-dependent branch, which is the kind of thing that is amplified by an
attacker who repeats it. The fix in `mlkem_kem.c` is branchless:

    int d = (int)x - (int)y;
    f[i] = (coef_t)(d + (Q & (d >> 31)));

After it the reference C measured **spread 0 cycles** over every case. The lesson is the usual one: a source that
reads as constant-time can be compiled into something that is not, so the check has to be on the compiled code's
timing, on the target.

A second finding in the same work: the case selection first changed an immediate in the program (the byte to flip),
and that alone moved the cycles by about 16,000, because it moved code across cache lines and branch predictor
entries. So `ct_main.c` takes the case from a volatile word in `.data`, and every case runs identical code.

## Measured cycles

Each case is its own simulation (Icarus, a cold core), one Decaps, the cycles between marker 0 and marker 1.
A case is the valid ciphertext with one byte changed, or a random ciphertext. Raw log: [data/ct_sweep.log](data/ct_sweep.log);
the data behind the plot is [const_time.json](const_time.json).

| Build | Cases | Distinct cycle counts | Spread |
|---|---|---|---|
| Reference C, constant-time compare | 6 (valid, byte 100, 700, 300, two random) | 1 | **0 cycles** |
| Xbrvdsp kernels, constant-time compare | 5 (valid, 700, 300, two random) | 1 | **0 cycles** |
| Reference C, **leaky** compare (teaching aid) | 6 (valid, bytes 0, 400, 767, 700, random) | 4 | **7,359 cycles** |

Decaps takes 1,395,112 cycles with the Xbrvdsp kernels and about 1.72 million with the reference C; the table of each
build is in the log. (The raw marks of a whole simulation differ by a few hundred cycles between cases, because the
program around the Decaps differs; the Decaps bracket is what is constant.)

### The leaky variant

`-DKEM_LEAKY_COMPARE` (`LEAKY=1 tests/bench/run_ct.sh`) replaces the constant-time compare and the conditional move
with `memcmp`-style code: stop at the first byte where c and c' differ, then branch on whether they did. It is a
**teaching aid**. It is not the default, no benchmark or demo uses it, and no build should. Its cycles:

| Case | First differing byte | Cycles | vs valid |
|---|---|---|---|
| valid | none | 1,717,837 | +0 |
| p0 | 0 | 1,710,478 | -7,359 |
| p400 | 400 | 1,714,334 | -3,503 |
| p767 | 767 | 1,717,816 | -21 |
| v1 | 700 (a different m') | 1,710,478 | -7,359 |
| rnd1 | random (a different m') | 1,710,478 | -7,359 |

The later the mismatch, the closer the cycles to the valid case's: the loop's early exit is visible, about 9.6
cycles per ciphertext byte before the mismatch. A timing attacker who can submit ciphertexts and time the answer would
read the position of the first difference between c and c'. (Cases where m' changes differ at byte 0 because
the re-encryption is then unrelated to c.)

### Warm start, and the Spike lockstep check

**Warm start.** The cold runs above start each Decaps from a cold core. `WARM=1` does one untimed valid Decaps first, so
the caches and the branch predictor are warm, then times the second ([data/ct_ref_warm.txt](data/ct_ref_warm.txt)). Reference C,
valid and a random ciphertext: both **1,720,001 cycles**, spread 0. A warm start is not faster here (the cold valid
Decaps is 1,717,973): the second run starts with a predictor and any cache state left by the first, which is not always
better. What matters is that the two are equal.

**Spike lockstep.** One case, the Xbrvdsp build's valid Decaps, was run on the core with a commit trace and
against Spike with the Xbrvdsp model (`LOCKSTEP=1`): **MATCH, 802,472 instructions**
([data/ct_ext_lockstep.log](data/ct_ext_lockstep.log)). The other cases run the same code on different data, and the
ML-KEM runs of `run_kem.sh` check the same code in lockstep. Only the one case was run, for time.

## On the board (1 Dec 2026)

**Setup.** The `kem_ext` (Xbrvdsp) board build at main d9138f3, 50 MHz, the full Vivado bitstream (sha256 prefix 8556b4fcde87cc5d),
loaded over JTAG into the FPGA's SRAM **afresh before every run**, so each run starts with a cold branch predictor and
cold caches. The laptop ran `fpga/kem/host.py --direction board-keygen --seed N`, once without and once with `--tamper`.
The board does KeyGen and Decaps; the laptop does Encaps. `--tamper` flips **one** byte of the ciphertext after Encaps
(byte 100, XOR 0x5A, `host.py` `board_keygen`), with a valid frame checksum, so the board's own Decaps is what rejects it. The cycles are the board
program's `mcycle` difference around the operation, read back with the TIMING request ([doc/kem_demo.md](kem_demo.md)), with the UART
idle. Every valid run printed `shared secrets MATCH`; every tampered run printed `implicit rejection: ... PASS`
(the board's secret differs from the honest one and equals the model's J(z || ct')). Logs:
[board_evidence/2026-12-01/](board_evidence/2026-12-01/).

| Key (`--seed`) | Decaps, valid | Decaps, tampered | KeyGen | Decaps against seed 1 | KeyGen against seed 1 |
|---|---:|---:|---:|---:|---:|
| 1 (two runs each way) | 1,397,493 | 1,397,493 | 1,289,817 | | |
| 2 | 1,397,620 | 1,397,620 | 1,289,945 | +127 | +128 |
| 3 | 1,397,767 | 1,397,767 | 1,290,095 | +274 | +278 |
| 4 | 1,397,861 | 1,397,861 | 1,290,167 | +368 | +350 |
| 5 | 1,397,909 | 1,397,909 | 1,290,235 | +416 | +418 |
| 6 | 1,481,245 | 1,481,245 | 1,373,579 | +83,752 | +83,762 |

**Result.** For every one of the 6 keys the Decaps cycle count of the valid and the tampered ciphertext is equal to the
cycle (spread 0), and the two seed-1 runs of each kind repeat exactly. The count does change **from key to key**, by up to 84,000
cycles (6 %), and never with the ciphertext's validity. This is the property REQ-SEC-4 states (valid against
tampered), now on the board for the Xbrvdsp build; the leaky compare was not run on the board.

**Where the key-to-key variation comes from (checked in the code, and by a count).** It is the rejection sampling of the
public matrix A, not the secret. `gen_matrix` calls `sample_ntt` for each of the four polynomials of A
(`tests/bench/mlkem_kem.c`, lines 231 to 249 and 278 to 289): it squeezes SHAKE128 blocks of 168 bytes and keeps a 12-bit
candidate only if it is below q (`if (d1 < Q)`, `if (d2 < Q && n < N)`, lines 243 and 245), so the number of blocks squeezed (a
Keccak permutation each) and the branch outcomes depend on rho. rho is the public seed in the encapsulation key. KeyGen calls
`gen_matrix` once (`pke_keygen`, line 307) and Decaps calls it once more in the re-encryption (`pke_encrypt`, line 343, from `ek` stored with the secret key), on the
same rho, which is why the two operations move together. A model of `sample_ntt` over the rho of the six seeds
(SHA3-512 of d and the parameter byte, then SHAKE128 of rho, j, i) needs 12 squeeze blocks over the four polynomials for seeds 1 to 5 and
**14 for seed 6** (4, 3, 3 and 4 blocks): two more Keccak permutations in each of KeyGen and Decaps, which is the size of the
+83,752 and +83,762 cycles (about 42,000 per permutation, the same order as one Keccak-f on this core, which was not measured separately). The
few-hundred-cycle steps between seeds 1 and 5 (same block count) fit the branch on `d < Q` being taken or not in different places (a mispredict is a
few cycles); that was not isolated by a measurement. The Decaps and KeyGen steps differ by up to 18 cycles for the same seed (368 against 350 for seed 4): not
separately explained, and small against the effect that was asked about. FIPS 203 treats rho and the matrix as public, so a timing that
depends on them tells nothing about s or the message; the measurement shows no dependence on the ciphertext, the only
attacker-chosen input.

**What this does not show.** One tampered byte per run, in the first part of the ciphertext (byte 100), not every position;
6 keys; the Xbrvdsp build only (the reference-C build has not been run on the board); a cold core each run, so a warm start was not
tried on the board (simulation: step 5); equal cycles are not equal power or EM (next section).

## What this does not show

Equal cycle counts mean **the time does not depend on the ciphertext's validity, in the simulation and on the board runs above**. They do not mean
the implementation is safe:

- **Power and electromagnetic leakage.** The cycle count is only the coarsest side channel. Two runs with the same
  cycle count can draw different power, because the data on the buses and in the registers differs (the Hamming
  weight and the transitions of the values), and that shows in power and EM traces. Nothing here measures that;
  the repository's power figures are estimates from activity, not a leakage assessment. Masking and hiding
  countermeasures are a different piece of work.
- **Caches and bigger systems.** This core runs from a flat SRAM with one small cache in some configurations, in a
  cold start; the Decaps here has no secret-dependent address, so a cache attacker has nothing to see in
  the access pattern, but that is a property of this code, shown by reading it, not by the cycle counts. On a bigger
  system with shared caches, a branch predictor shared with other software, speculation, or a variable-time divider
  or multiplier, the same C code can behave differently: a measurement on this core says nothing about those.
- **Other cores and compilers.** A different compiler version or flag can turn the same source back into a branch,
  as `sample_cbd` shows. Re-measure after any change to the code or the toolchain; `run_ct.sh` and the CI job do.
- **Samples are not a proof.** A handful of ciphertexts per build, chosen to exercise the compare and the message
  recovery, with a cold core each time. Equal cycles over them is evidence, not a proof of independence.

## Running it

    tests/bench/run_ct.sh ref [name:byte:xor ...]    # reference C
    tests/bench/run_ct.sh ext                         # Xbrvdsp kernels
    LEAKY=1 CT_EXPECT=leaky tests/bench/run_ct.sh ref valid:0:0 p0:0:1 p400:400:1 p767:767:1
    WARM=1 tests/bench/run_ct.sh ref valid:0:0 rnd1:65535:1
    LOCKSTEP=1 SPIKE=... tests/bench/run_ct.sh ext valid:0:0
    python3 tests/bench/ct_plot.py tests/bench/build doc    # doc/img/const_time.png, doc/const_time.json

`ct_report.py` exits non-zero if the constant-time builds' cycle counts are not all equal, or (with `CT_EXPECT=leaky`)
if the leaky build's are. The CI job `const-time` runs the three builds in parallel, a few cases each, in a few minutes.

The board's run (`fpga/kem/host.py`, the KEM board program) reads `mcycle` itself and is described under "On the board"
above. `ct_cycles_begin()` and `ct_cycles_end()` in `ct_main.c` (`CT_BOARD_COUNTERS`) remain an unused hook for the
single-Decaps program on the board.

![Decaps cycles over the trials](img/const_time.png)
