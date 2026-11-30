# Masked ML-KEM Decaps (first order)

Constant time (`doc/constant_time.md`) says the *cycles* of Decaps do not depend on the secret key. It says nothing
about the *power* the core draws in each of those cycles, and power does depend on the data: a register that holds a
value with more ones in it draws, very slightly, more current. This page is about the standard defence, masking, as
built for ML-KEM-512 on BRV32P: what is split, how, what it costs, and, just as important, what is not covered.

**Status.** Specified (`REQ-SEC-6` in `doc/specification.md`) before it was built. Built in simulation for the
reference C and the Xbrvdsp kernels: correctness and cycle cost are measured below. **Whether the masking actually
removes first-order leakage is not shown by this page**: that is a leakage assessment (REQ-SEC-7, brief D9c), and a
masked program on a pipeline can leak through a path the source does not show. Until that assessment exists, this is
"masked in the algorithm", not "measured secure".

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
   the source showing it (it may reassociate `(a ^ r) ^ b` into `a ^ b ^ r`). The code puts compiler barriers where
   the order matters, and the build has a deliberately broken variant (below) so the assessment can prove it can
   see the difference.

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

## The deliberately broken mask

`-DKEM_BROKEN_MASK` (`BROKEN=1` in the scripts) replaces the decode with one that **adds the two arithmetic shares
in one register** (`x = a + b mod q`) and then splits only the *output* bit. The results are correct, the result is
still shared, and a reader of the source could miss it: yet the unmasked coefficient is in a register, so the
decode leaks as an unmasked one does. This is a teaching aid for the leakage assessment (D9c, D9d): a test that
cannot tell it from the real masked build is not a test. It is **never the default**, is named in the build tag
(`_masked_broken`), and is not in any benchmark or result table except where labelled.

## Correctness

(Filled in below as each check ran.)
