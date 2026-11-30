/* mlkem_masked.inc — first-order masked ML-KEM-512 Decaps (doc/masked_mlkem.md).
   Included at the end of mlkem_kem.c when built with -DKEM_MASKED, so it shares
   that file's polynomial back end (reference or Xbrvdsp) and its static helpers.

   What is masked, and what is not (the honest list is in the document):
     masked   the secret-key polynomials s: held as two arithmetic shares mod q
              (s = s0 + s1), refreshed with fresh randomness on every Decaps,
              through the NTT-domain products and the inverse NTT;
              the message decode: arithmetic shares -> boolean shares of the
              message bits (a masked adder and three masked comparisons);
              the re-encryption compare: on boolean shares, with a masked AND
              tree, so no register holds c ^ c' unmasked.
     NOT yet  Keccak (the hashes G, J run on the recombined message m' and on z),
              and so the re-encryption that follows. The recombination of m' is
              marked UNMASK POINT below: until masked Keccak exists it is the
              first-order weak spot, and what protects the long-term key s is only
              the part before it.
     also     masked_cbd (masked centred binomial sampling) is complete and
              tested but not wired into Decaps: Decaps samples from a PRF output
              that is already unmasked at that point. It is for KeyGen and for a
              masked-Keccak Decaps.

   Randomness: a small PRNG (xoshiro128**) seeded on every operation from sixteen
   Zkr `seed` reads (256 raw bits), conditioned by SHA3-256. This is a mask
   generator, not a key generator; a stronger DRBG is the upgrade path. Words
   drawn per Decaps are counted in mask_words_used (doc/masked_mlkem.md). */

/* ---- the mask generator -------------------------------------------------- */

typedef struct { uint32_t s[4]; unsigned words; } prng_t;

static inline uint32_t rotl32(uint32_t x, unsigned k) { return (x << k) | (x >> (32 - k)); }

static uint32_t prng_next(prng_t *p)               /* xoshiro128** */
{
  uint32_t r = rotl32(p->s[1] * 5, 7) * 9, t = p->s[1] << 9;
  p->s[2] ^= p->s[0];
  p->s[3] ^= p->s[1];
  p->s[1] ^= p->s[2];
  p->s[0] ^= p->s[3];
  p->s[2] ^= t;
  p->s[3] = rotl32(p->s[3], 11);
  p->words++;
  return r;
}

/* uniform in [0, q) to within 2^-20 (multiply-high, no rejection loop: the
   cycles do not depend on the random values) */
static uint32_t prng_q(prng_t *p)
{
  return (uint32_t)(((uint64_t)prng_next(p) * Q) >> 32);
}

#ifdef __riscv
static inline uint32_t seed_read(void)             /* Zkr: read only with a write (csrrw) */
{
  uint32_t v;
  __asm__ volatile ("csrrw %0, 0x015, zero" : "=r" (v));
  return v;
}
#else
uint32_t mask_host_seed = 1;                       /* the host stands in for the noise source */
static inline uint32_t seed_read(void)
{
  mask_host_seed = mask_host_seed * 1103515245u + 12345u;
  return 0x80000000u | (mask_host_seed >> 16);
}
#endif

/* Sixteen ES16 reads, conditioned with SHA3-256. 0 on success, -1 if the source is DEAD.
   -DMASK_SEED_LOCKSTEP (the Spike lockstep build only): the same sixteen reads are issued, but their
   values are ignored and a constant is used, so that the core and Spike run identical code with identical
   masks (Spike's entropy is not the core's); the masks are then not random. */
static int prng_seed(prng_t *p)
{
  uint8_t raw[32], h[32];
#ifdef MASK_SEED_LOCKSTEP
  for (unsigned i = 0; i < 16; i++)
    (void)seed_read();
  for (unsigned i = 0; i < 32; i++)
    raw[i] = (uint8_t)(0x5C ^ (i * 29));
#else
  unsigned n = 0;
  while (n < 16) {
    uint32_t v = seed_read();
    unsigned opst = v >> 30;
    if (opst == 3)
      return -1;                                    /* DEAD: a hard error, never retried */
    if (opst == 2) {                                /* ES16 (BIST and WAIT: read again) */
      raw[2 * n] = (uint8_t)v;
      raw[2 * n + 1] = (uint8_t)(v >> 8);
      n++;
    }
  }
#endif
  sha3_256(h, raw, 32);
  for (unsigned i = 0; i < 4; i++)
    p->s[i] = h[4 * i] | (h[4 * i + 1] << 8) | ((uint32_t)h[4 * i + 2] << 16) | ((uint32_t)h[4 * i + 3] << 24);
  if ((p->s[0] | p->s[1] | p->s[2] | p->s[3]) == 0)
    p->s[0] = 1;
  p->words = 0;
  return 0;
}

/* ---- boolean-shared words and the masked AND ----------------------------- */

typedef struct { uint32_t a, b; } sh_t;            /* the value is a ^ b */

/* keeps the compiler from reassociating the xors: the order below is the masking */
#define HOLD(x) __asm__ volatile ("" : "+r" (x))

/* ISW AND with one fresh random word r: z = x & y. The partial products are added to r first, so
   no intermediate is a function of the unmasked inputs. */
static sh_t sec_and(sh_t x, sh_t y, uint32_t r)
{
  uint32_t t = r ^ (x.a & y.b);
  HOLD(t);
  t ^= x.b & y.a;
  HOLD(t);
  sh_t z = { (x.a & y.a) ^ t, (x.b & y.b) ^ r };
  return z;
}

/* Kogge-Stone prefix over bits 0..13: on return bit i of g is the carry out of bits 0..i (no carry in).
   p is consumed. Four levels (1, 2, 4, 8); the last needs no new p. 7 secure ANDs. */
static sh_t carry_prefix(sh_t g, sh_t p, prng_t *rng)
{
  for (unsigned d = 1; d <= 8; d <<= 1) {
    sh_t gs = { g.a << d, g.b << d };
    sh_t pg = sec_and(p, gs, prng_next(rng));
    g.a ^= pg.a;
    g.b ^= pg.b;
    if (d < 8) {
      sh_t ps = { p.a << d, p.b << d };
      p = sec_and(p, ps, prng_next(rng));
    }
  }
  return g;
}

/* s >= c for the shared 13-bit s, c public: the carry out of bit 13 of s + (2^14 - c). One bit,
   shared. 7 secure ANDs; the generate word is a public AND of each share (linear). */
static sh_t __attribute__((unused)) ge_const(sh_t s, uint32_t c, prng_t *rng)
{
  uint32_t k = (1u << 14) - c;
  sh_t g = { s.a & k, s.b & k };
  sh_t p = { s.a ^ k, s.b };
  g = carry_prefix(g, p, rng);
  sh_t r = { (g.a >> 13) & 1, (g.b >> 13) & 1 };
  return r;
}

/* ---- decode: arithmetic shares mod q -> boolean shares of Compress_1 ------ */

/* One coefficient x = (a + b) mod q, a and b the two shares in [0, q): the message bit is 1 iff
   833 <= x <= 2496. With a' = a - 833 mod q and s = a' + b (0 <= s < 2q), x - 833 mod q < 1664 iff
   [s < 1664] ^ [s < q] ^ [s < q + 1664]. s is formed in boolean shares by a masked adder (Kogge-Stone,
   8 secure ANDs), each comparison is one more masked carry chain (7), 31 random words in all with the
   two used to turn a' and b into boolean shares. */
static sh_t decode_bit(uint32_t a, uint32_t b, prng_t *rng)
{
#ifdef KEM_BROKEN_MASK
  /* DELIBERATELY BROKEN, NEVER THE DEFAULT (teaching aid for the leakage assessment, doc/masked_mlkem.md):
     the two arithmetic shares are added in ONE register. The output is still a correct sharing of the bit, but
     x itself sits in a register, so first-order leakage of x is exactly what an unmasked decode has. */
  uint32_t x = a + b;
  x -= Q & (0u - (x >= Q));                        /* x mod q: the unmasked value, in the clear */
  uint32_t bit = (x >= 833 && x <= 2496);
  uint32_t r = prng_next(rng) & 1;
  sh_t o = { bit ^ r, r };
  return o;
#else
  int32_t t = (int32_t)a + (int32_t)(Q - 833) - Q;  /* a' = a - 833 mod q, a public constant on one share */
  t += Q & (t >> 31);
  uint32_t ra = prng_next(rng), rb = prng_next(rng);
  sh_t A = { (uint32_t)t ^ ra, ra }, B = { b ^ rb, rb };
  sh_t p = { A.a ^ B.a, A.b ^ B.b };
  sh_t g = sec_and(A, B, prng_next(rng));
  sh_t c = carry_prefix(g, p, rng);                 /* c bit i: carry out of bit i of a' + b */
  sh_t s = { p.a ^ (c.a << 1), p.b ^ (c.b << 1) };  /* sum bits: p ^ carry-in */
  sh_t g1 = ge_const(s, 1664, rng), g2 = ge_const(s, Q, rng), g3 = ge_const(s, Q + 1664, rng);
  sh_t o = { 1u ^ g1.a ^ g2.a ^ g3.a, g1.b ^ g2.b ^ g3.b };
  return o;
#endif
}

/* all 256 message bits, packed least significant first, as two byte arrays whose xor is the message */
static void decode_shared(uint8_t m0[SYM_BYTES], uint8_t m1[SYM_BYTES], const poly w0, const poly w1, prng_t *rng)
{
  for (unsigned i = 0; i < SYM_BYTES; i++) {
    uint32_t acc0 = 0, acc1 = 0;
    for (unsigned j = 0; j < 8; j++) {
      sh_t o = decode_bit((uint16_t)w0[8 * i + j], (uint16_t)w1[8 * i + j], rng);
      acc0 |= (o.a & 1) << j;
      acc1 |= (o.b & 1) << j;
    }
    m0[i] = (uint8_t)acc0;
    m1[i] = (uint8_t)acc1;
  }
}

/* ---- the shared secret key ------------------------------------------------ */

typedef struct {
  poly s0[K], s1[K];                    /* s = s0 + s1 mod q, NTT domain, in [0, q) */
  uint8_t pub[KEM_EK_BYTES + 2 * SYM_BYTES];   /* ek || H(ek) || z, as in dk */
} dkm_t;

static void add_mod(coef_t *r, uint32_t x)          /* *r = (*r + x) mod q, branch-free */
{
  int32_t t = (int32_t)(uint16_t)*r + (int32_t)x - Q;
  *r = (coef_t)(t + (Q & (t >> 31)));
}
static void sub_mod(coef_t *r, uint32_t x)
{
  int32_t t = (int32_t)(uint16_t)*r - (int32_t)x;
  *r = (coef_t)(t + (Q & (t >> 31)));
}

/* PROVISIONING, once per key (at KeyGen in a full design): split dk's s into shares. This load of s is
   the one place the unmasked key passes through registers; a deployment shares the key where it is
   generated or stores only shares. Draws K*256 random coefficients. Returns 0, or -1 if Zkr is DEAD. */
int kem_dk_share(dkm_t *d, const uint8_t dk[KEM_DK_BYTES])
{
  prng_t rng;
  if (prng_seed(&rng))
    return -1;
  for (unsigned i = 0; i < K; i++) {
    byte_decode(d->s1[i], dk + POLY_BYTES * i, 12);
    for (unsigned j = 0; j < N; j++) {
      uint32_t r = prng_q(&rng);
      d->s0[i][j] = (coef_t)r;
      sub_mod(&d->s1[i][j], r);
    }
  }
  copy(d->pub, dk + K * POLY_BYTES, sizeof d->pub);
  return 0;
}

/* a fresh sharing of the same s: s0 += r, s1 -= r. 2 K 256 random coefficients' worth: K*256 words. */
static void refresh(dkm_t *d, prng_t *rng)
{
  for (unsigned i = 0; i < K; i++)
    for (unsigned j = 0; j < N; j++) {
      uint32_t r = prng_q(rng);
      add_mod(&d->s0[i][j], r);
      sub_mod(&d->s1[i][j], r);
    }
}

/* ---- masked decryption ------------------------------------------------------ */

/* m0 ^ m1 = the message. w = v - NTT^-1(s o NTT(u)) is linear in s, and u, v are public, so each share
   goes through the unmasked polynomial back end on its own: w0 = v - (s0 u), w1 = -(s1 u). */
static void pke_decrypt_masked(uint8_t m0[SYM_BYTES], uint8_t m1[SYM_BYTES], dkm_t *d,
                               const uint8_t c[KEM_CT_BYTES], prng_t *rng)
{
  poly u[K], v, w0, w1, zero;
  const coef_t *us[K], *ss[K];
  refresh(d, rng);
  for (unsigned i = 0; i < K; i++) {
    byte_decode(u[i], c + 32 * KEM_DU * i, KEM_DU);
    decompress(u[i], KEM_DU);
    poly_ntt(u[i]);
    us[i] = u[i];
  }
  byte_decode(v, c + 32 * KEM_DU * K, KEM_DV);
  decompress(v, KEM_DV);
  for (unsigned i = 0; i < N; i++)
    zero[i] = 0;
  for (unsigned i = 0; i < K; i++)
    ss[i] = d->s0[i];
  poly_basemul_acc(w0, ss, us);
  poly_invntt(w0);
  poly_sub(w0, v, w0);
  poly_normalise(w0);
  for (unsigned i = 0; i < K; i++)
    ss[i] = d->s1[i];
  poly_basemul_acc(w1, ss, us);
  poly_invntt(w1);
  poly_sub(w1, zero, w1);
  poly_normalise(w1);
  decode_shared(m0, m1, w0, w1, rng);
}

/* ---- masked compare ---------------------------------------------------------- */

static uint32_t ld32(const uint8_t *p)
{
  return p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

/* 1 iff c == c2, from boolean shares of c2 (c2 itself is split with fresh random words here, since without
   masked Keccak/re-encryption it exists unshared upstream). The bytes of c ^ c2 are never together: the
   equality bits (1 where the words agree) are ANDed down a tree of secure ANDs, and only the final bit is
   recombined (that bit is public by design: it selects the key). 192 + 5 secure ANDs, 192 random words for the
   split and 197 for the ANDs. */
static uint32_t compare_masked(const uint8_t c[KEM_CT_BYTES], const uint8_t c2[KEM_CT_BYTES], prng_t *rng)
{
  sh_t acc = { 0xFFFFFFFFu, 0 };
  for (unsigned i = 0; i < KEM_CT_BYTES / 4; i++) {
    uint32_t r = prng_next(rng);
    uint32_t t = ld32(c2 + 4 * i) ^ r;
    HOLD(t);
    sh_t e = { ~(t ^ ld32(c + 4 * i)), r };         /* shares of (word equal ? ones : zeros) per bit */
    acc = sec_and(acc, e, prng_next(rng));
  }
  for (unsigned sh = 16; sh >= 1; sh >>= 1) {
    sh_t hi = { acc.a >> sh, acc.b >> sh };
    acc = sec_and(acc, hi, prng_next(rng));
  }
  return (acc.a ^ acc.b) & 1;                       /* UNMASK POINT (compare result: public) */
}

/* ---- masked centred binomial sampling ----------------------------------------- */

/* One bit given as boolean shares (x0, x1 in {0,1}) -> arithmetic shares mod q (A0 + A1 = x0 ^ x1):
   A0 = r, A1 = (x0 ^ x1) - r, built as a select on the share x1 between two values that are each
   masked by r. */
static void bit_to_arith(uint32_t x0, uint32_t x1, prng_t *rng, uint32_t *A0, uint32_t *A1)
{
  uint32_t r = prng_q(rng);
  int32_t c0 = (int32_t)x0 - (int32_t)r, c1 = 1 - (int32_t)x0 - (int32_t)r;   /* x0 ^ x1 - r for x1 = 0, 1 */
  c0 += Q & (c0 >> 31);
  c1 += Q & (c1 >> 31);
  uint32_t m = 0u - (x1 & 1);
  HOLD(m);
  *A0 = r;
  *A1 = (uint32_t)c0 ^ (m & ((uint32_t)c0 ^ (uint32_t)c1));
}

/* SamplePolyCBD_eta of b0 ^ b1 (64 eta bytes each): f0 + f1 = the coefficients mod q. 2 eta random words per
   coefficient. For masked Keccak (whose output is boolean shares) and KeyGen; tested standalone. */
void masked_cbd(coef_t f0[N], coef_t f1[N], const uint8_t *b0, const uint8_t *b1, unsigned eta, prng_t *rng)
{
  for (unsigned i = 0; i < N; i++) {
    uint32_t a0 = 0, a1 = 0, bit = 2 * i * eta;
    for (unsigned j = 0; j < 2 * eta; j++, bit++) {
      uint32_t x0 = (b0[bit >> 3] >> (bit & 7)) & 1, x1 = (b1[bit >> 3] >> (bit & 7)) & 1, A0, A1;
      bit_to_arith(x0, x1, rng, &A0, &A1);
      if (j < eta) {                                /* x bits add, y bits subtract */
        a0 += A0;
        a1 += A1;
      } else {
        a0 += Q - A0;
        a1 += Q - A1;
      }
    }
    f0[i] = (coef_t)(a0 % Q);
    f1[i] = (coef_t)(a1 % Q);
  }
}

/* ---- Decaps ---------------------------------------------------------------------- */

unsigned mask_words_used;                           /* random words drawn by the last Decaps */

/* As kem_decaps, with the shared key. Returns 0, or -1 if the entropy source is DEAD (key not written). */
int kem_decaps_masked(uint8_t key[SYM_BYTES], dkm_t *d, const uint8_t c[KEM_CT_BYTES])
{
  const uint8_t *ek = d->pub, *h = ek + KEM_EK_BYTES, *z = h + SYM_BYTES;
  uint8_t mp[2 * SYM_BYTES], m1[SYM_BYTES], buf[SYM_BYTES + KEM_CT_BYTES], g[64], kbar[SYM_BYTES];
  uint8_t c2[KEM_CT_BYTES];
  prng_t rng;
  if (prng_seed(&rng))
    return -1;
  pke_decrypt_masked(mp, m1, d, c, &rng);
  for (unsigned i = 0; i < SYM_BYTES; i++)
    mp[i] ^= m1[i];                                 /* UNMASK POINT (message): until masked Keccak, m' is formed here */
  copy(mp + SYM_BYTES, h, SYM_BYTES);
  sha3_512(g, mp, 2 * SYM_BYTES);
  copy(buf, z, SYM_BYTES);
  copy(buf + SYM_BYTES, c, KEM_CT_BYTES);
  shake256(kbar, SYM_BYTES, buf, SYM_BYTES + KEM_CT_BYTES);
  pke_encrypt(c2, ek, mp, g + SYM_BYTES);
  uint8_t eq = (uint8_t)compare_masked(c, c2, &rng);
  uint8_t mask = (uint8_t)(eq - 1);                 /* 0xFF if the compare failed */
  for (unsigned i = 0; i < SYM_BYTES; i++)
    key[i] = g[i] ^ (mask & (g[i] ^ kbar[i]));
  mask_words_used = rng.words;
  return 0;
}

/* the one shared key the benchmark programs use (kem_main.c, ct_main.c) */
static dkm_t kem_dkm;
int kem_dk_share_g(const uint8_t dk[KEM_DK_BYTES]) { return kem_dk_share(&kem_dkm, dk); }
int kem_decaps_masked_g(uint8_t key[SYM_BYTES], const uint8_t c[KEM_CT_BYTES]) { return kem_decaps_masked(key, &kem_dkm, c); }
