/* leak_windows.inc — the short windows of the leakage assessment (doc/leakage_assessment.md).
   Included at the end of tests/bench/mlkem_kem.c when built with -DLEAK_WINDOWS, so it shares that file's
   static helpers: with -DKEM_MASKED the windows run the REAL masked code (decode_bit, compare_masked, sec_and)
   from mlkem_masked.inc, with -DKEM_BROKEN_MASK the deliberately broken decode_bit; without KEM_MASKED they run
   the unmasked reference expressions. Nothing here is a second copy of the masked algorithms except
   leak_compare_shared_window, whose loop body is compare_masked's with the input split left out (see its comment).

   Each window function is called between BENCH_MARK(1) and BENCH_MARK(2) by leak_main.c. All inputs are
   prepared BEFORE the window (the preparation is outside the trace); the window reads them from memory, as the
   real code does. The result goes to a volatile sink so nothing is optimised away. */

volatile uint32_t leak_sink[8];

/* harness randomness (outside the windows): splitmix32 */
static uint32_t leak_sm(uint32_t *s)
{
  uint32_t z = (*s += 0x9E3779B9u);
  z = (z ^ (z >> 16)) * 0x85EBCA6Bu;
  z = (z ^ (z >> 13)) * 0xC2B2AE35u;
  return z ^ (z >> 16);
}

#define LEAK_NC 2                                   /* coefficients per decode window */
static uint32_t leak_ab[2 * LEAK_NC];               /* masked: a0 b0 a1 b1 (shares); unmasked: x0 x1 */
static uint32_t leak_acc[4 * LEAK_NC];
static coef_t leak_h0[LEAK_NC], leak_h1[LEAK_NC];   /* the same shares as 16-bit coefficients (what decode_shared reads) */

#ifdef KEM_MASKED
static prng_t leak_rng;                             /* the mask generator, state set from the trace's seed */
static void leak_rng_set(uint32_t seed)
{
  uint32_t s = seed ^ 0xA5A5A5A5u;
  for (unsigned i = 0; i < 4; i++)
    leak_rng.s[i] = leak_sm(&s) | (i == 0);
  leak_rng.words = 0;
}
#endif

/* x pair (secret coefficients, two 16-bit halves of xw) -> inputs. Masked: fresh random arithmetic shares. */
void leak_prep_decode(uint32_t xw, uint32_t seed)
{
  uint32_t x[LEAK_NC] = { xw & 0xFFFF, xw >> 16 };
#ifdef KEM_MASKED
  uint32_t s = seed;
  leak_rng_set(seed);
  for (unsigned i = 0; i < LEAK_NC; i++) {
    uint32_t a = (uint32_t)(((uint64_t)leak_sm(&s) * Q) >> 32);
    int32_t b = (int32_t)x[i] - (int32_t)a;
    b += Q & (b >> 31);
    leak_ab[2 * i] = a;
    leak_ab[2 * i + 1] = (uint32_t)b;
    leak_h0[i] = (coef_t)a;
    leak_h1[i] = (coef_t)b;
  }
#else
  (void)seed;
  for (unsigned i = 0; i < LEAK_NC; i++)
    leak_ab[i] = x[i];
#endif
}

__attribute__((noinline))
void leak_decode_window(void)
{
#ifdef KEM_MASKED
  for (unsigned i = 0; i < LEAK_NC; i++) {
#if DECODE_ASM
    uint32_t *acc = &leak_acc[4 * i];                /* as decode_shared, but in a static array that the routine fills and nothing */
    acc[0] = 0;                                      /* in C reads back: C code that loaded the two shares into one register would */
    acc[1] = 0;                                      /* toggle it by their XOR (a harness leak, found by the t-test) */
    acc[2] = 0;
    acc[3] = 0;
    decode_bit_acc(&leak_h0[i], &leak_h1[i], &leak_rng, acc, 0);
#else
    sh_t o = decode_bit(leak_ab[2 * i], leak_ab[2 * i + 1], &leak_rng);
    leak_sink[2 * i] = o.a;
    SEP();
    leak_sink[2 * i + 1] = o.b;
    SEP();
#endif
  }
#else
  for (unsigned i = 0; i < LEAK_NC; i++)             /* Compress_1, as compress() in this file */
    leak_sink[i] = (((leak_ab[i] << 1) + Q / 2) / Q) & 1;
#endif
}

/* ---- compare windows -------------------------------------------------------------------------- */

static uint8_t leak_c[KEM_CT_BYTES];                /* the received ciphertext (public) */
#if !defined(KEM_MASKED) || LEAK_TARGET == 2
static uint8_t leak_c2[KEM_CT_BYTES];               /* the re-encrypted one (the secret-dependent input) */
#endif
#define LEAK_CMPW 48                                /* words in the shares-in compare window */
static uint32_t leak_c2a[LEAK_CMPW], leak_c2b[LEAK_CMPW];

/* class 0: c2 == c (the re-encryption matches); class 1: c2 uniformly random (it does not).
   Targets 2 (as built) needs c2 in memory: that is the point of that window (c' exists unshared upstream).
   The shares-in windows (targets 3, 5, 6) must not leave an unshared c2 anywhere in memory: the data port and the
   cache's idle reads show whatever sits in the cache, and a first version that kept leak_c2 for all targets
   leaked it through the bus-weight column of an otherwise clean window. Their shares are made word by word. */
void leak_prep_compare(uint32_t cls, uint32_t seed)
{
  uint32_t s = seed ^ 0x1234567u;
  uint32_t m = 0u - (cls & 1);                                   /* all ones for the random class: the preparation has no branch on the class, */
  for (unsigned i = 0; i < KEM_CT_BYTES; i += 4) {               /* so it cannot change which instruction lines or predictor entries the window finds */
    uint32_t r = leak_sm(&s), cw = 0x9E3779B1u * (i + 1);        /* c: a fixed public pattern */
    for (unsigned j = 0; j < 4; j++) {
      leak_c[i + j] = (uint8_t)(cw >> (8 * j));
#if !defined(KEM_MASKED) || LEAK_TARGET == 2
      leak_c2[i + j] = (uint8_t)((r & m) >> (8 * j)) | (uint8_t)((cw & ~m) >> (8 * j));
#endif
    }
  }
#ifdef KEM_MASKED
  leak_rng_set(seed);
#if LEAK_TARGET != 2
  for (unsigned i = 0; i < LEAK_CMPW; i++) {                      /* c2 as boolean shares, fresh per trace */
    uint32_t r = leak_sm(&s), w1 = leak_sm(&s), w = (w1 & m) | ((0x9E3779B1u * (4 * i + 1)) & ~m);
    leak_c2a[i] = w ^ r;
    leak_c2b[i] = r;
  }
#endif
#endif
}

#if !defined(KEM_MASKED) || LEAK_TARGET == 2
__attribute__((noinline))
void leak_compare_window(void)
{
#ifdef KEM_MASKED
  leak_sink[0] = compare_masked(leak_c, leak_c2, &leak_rng);     /* as built: c2 arrives unshared */
#else
  uint32_t diff = 0;                                             /* as kem_decaps: OR of the XORs */
  for (unsigned i = 0; i < KEM_CT_BYTES; i++)
    diff |= leak_c[i] ^ leak_c2[i];
  leak_sink[0] = diff;
#endif
}
#endif

#ifdef KEM_MASKED
/* The compare of a re-encryption that already arrives as boolean shares (what a masked re-encryption would
   hand over): compare_step() over LEAK_CMPW words, then compare_tree(): the REAL code of mlkem_masked.inc, with the
   per-word split of compare_masked left out (the input is read as two share words from memory) and a shorter
   window. Built with -DMASK_SEP=0 it is the unseparated code. */
__attribute__((noinline))
void leak_compare_shared_window(void)
{
  sh_t acc = { 0xFFFFFFFFu, 0 };
  for (unsigned i = 0; i < LEAK_CMPW; i++)
    compare_step(&acc, leak_c2a[i], ld32(leak_c + 4 * i), &leak_c2b[i], &leak_rng);
  acc = compare_tree(acc, &leak_rng);
  leak_sink[0] = acc.a;                              /* the two shares of the result are stored, not recombined: the */
  SEP();                                             /* recombination is compare_masked's designed UNMASK POINT */
  leak_sink[1] = acc.b;
}
#endif

#ifdef KEM_MASKED
/* ---- EXPERIMENT (not part of the masked Decaps): the same compare with the two shares of every value kept
   apart in time. The finding of the assessment is that this pipeline writes the two shares of a value in
   consecutive cycles (EX/MEM/WB registers, register-file write wire), so the toggle count between them is their
   XOR, the unmasked value. ISO() writes a constant 0 through the pipeline between the two shares, so no stage
   register sees share a followed by share b. Whether that is enough is what target 5 measures; it is a
   software stand-in for a share-isolating instruction, and it costs the extra instructions counted in the
   document. The loop is the shared compare of leak_compare_shared_window with ISO() between share writes. */
#define ISO() do { uint32_t z_; __asm__ volatile ("li %0, 0" : "=r" (z_)); } while (0)

static sh_t sec_and_iso(sh_t x, sh_t y, uint32_t r)
{
  uint32_t t = r ^ (x.a & y.b);
  HOLD(t);
  t ^= x.b & y.a;
  HOLD(t);
  uint32_t za = (x.a & y.a) ^ t;
  HOLD(za);
  ISO();
  uint32_t rr = r;
  HOLD(rr);
  uint32_t zb = (x.b & y.b) ^ rr;
  HOLD(zb);
  ISO();
  sh_t z = { za, zb };
  return z;
}

__attribute__((noinline))
void leak_compare_isolated_window(void)
{
  sh_t acc = { 0xFFFFFFFFu, 0 };
  for (unsigned i = 0; i < LEAK_CMPW; i++) {
    uint32_t ea = ~(leak_c2a[i] ^ ld32(leak_c + 4 * i));
    HOLD(ea);
    ISO();
    uint32_t eb = leak_c2b[i];
    HOLD(eb);
    ISO();
    sh_t e = { ea, eb };
    acc = sec_and_iso(acc, e, prng_next(&leak_rng));
  }
  for (unsigned sh = 16; sh >= 1; sh >>= 1) {
    uint32_t ha = acc.a >> sh;
    HOLD(ha);
    ISO();
    uint32_t hb = acc.b >> sh;
    HOLD(hb);
    ISO();
    sh_t hi = { ha, hb };
    acc = sec_and_iso(acc, hi, prng_next(&leak_rng));
  }
  leak_sink[0] = acc.a;
  ISO();
  leak_sink[1] = acc.b;
}
#endif

#ifdef KEM_MASKED
/* ---- EXPERIMENT 2 (target 6): shares kept at least a pipeline apart. The core has five stages, so a value
   written by one instruction can still sit in a stage register four instructions later; two shares of one
   value in different stages in the same cycle add their weights, and a share followed by the other in a stage
   register toggles by their XOR. ISOK() puts five constant writes between the uses of two different shares;
   every operand is passed through an empty asm just before its use so the compiler cannot move the use. */
#define ISOK() do { ISO(); ISO(); ISO(); ISO(); ISO(); } while (0)

static inline __attribute__((always_inline)) sh_t sec_and_iso5(sh_t x, sh_t y, uint32_t r)
{
  uint32_t xa = x.a, yb = y.b;
  HOLD(xa); HOLD(yb);
  uint32_t t = r ^ (xa & yb);
  HOLD(t);
  ISOK();
  uint32_t xb = x.b, ya = y.a;
  HOLD(xb); HOLD(ya);
  uint32_t u = xb & ya;
  HOLD(u);
  t ^= u;
  HOLD(t);
  ISOK();
  uint32_t xa2 = x.a, ya2 = y.a;
  HOLD(xa2); HOLD(ya2);
  uint32_t za = (xa2 & ya2) ^ t;
  HOLD(za);
  ISOK();
  uint32_t xb2 = x.b, yb2 = y.b, rr = r;
  HOLD(xb2); HOLD(yb2); HOLD(rr);
  uint32_t zb = (xb2 & yb2) ^ rr;
  HOLD(zb);
  ISOK();
  sh_t z = { za, zb };
  return z;
}

__attribute__((noinline))
void leak_compare_isolated5_window(void)
{
  sh_t acc = { 0xFFFFFFFFu, 0 };
  for (unsigned i = 0; i < LEAK_CMPW; i++) {
    uint32_t ca = leak_c2a[i];
    HOLD(ca);
    uint32_t pub = ld32(leak_c + 4 * i);
    HOLD(pub);
    uint32_t ea = ~(ca ^ pub);
    HOLD(ea);
    ISOK();
    uint32_t eb = leak_c2b[i];
    HOLD(eb);
    ISOK();
    sh_t e = { ea, eb };
    acc = sec_and_iso5(acc, e, prng_next(&leak_rng));
  }
  for (unsigned sh = 16; sh >= 1; sh >>= 1) {
    uint32_t ha = acc.a >> sh;
    HOLD(ha);
    ISOK();
    uint32_t hb = acc.b >> sh;
    HOLD(hb);
    ISOK();
    sh_t hi = { ha, hb };
    acc = sec_and_iso5(acc, hi, prng_next(&leak_rng));
  }
  leak_sink[0] = acc.a;
  ISOK();
  leak_sink[1] = acc.b;
}
#endif

/* ---- correctness check ON THE CORE of the masked decode (-DLEAK_DECODE_CHECK, tests/leakage/run_decode_check.sh):
   every x in [0, q), split with fresh random shares, through decode_shared (the routine Decaps uses), against the plain
   rule. The host test (masked_host_test.c) cannot run decode_bit_acc: it is RISC-V assembly. Returns the number of
   wrong bits (0: pass). */
#if defined(KEM_MASKED) && defined(LEAK_DECODE_CHECK)
int leak_decode_check(unsigned reps)
{
  prng_t rng;
  uint32_t s = 0x12345u;
  leak_rng_set(0x777u);
  rng = leak_rng;
  poly w0, w1;
  uint8_t m0[SYM_BYTES], m1[SYM_BYTES];
  int bad = 0;
  for (unsigned rep = 0; rep < reps; rep++)
    for (unsigned base = 0; base < Q; base += N) {
      for (unsigned i = 0; i < N; i++) {
        uint32_t x = (base + i < Q) ? base + i : 0;
        uint32_t a = (uint32_t)(((uint64_t)leak_sm(&s) * Q) >> 32);
        int32_t b = (int32_t)x - (int32_t)a;
        b += Q & (b >> 31);
        w0[i] = (coef_t)a;
        w1[i] = (coef_t)b;
      }
      decode_shared(m0, m1, w0, w1, &rng);
      for (unsigned i = 0; i < N; i++) {
        uint32_t x = (base + i < Q) ? base + i : 0;
        unsigned want = (x >= 833 && x <= 2496);
        unsigned got = ((m0[i >> 3] ^ m1[i >> 3]) >> (i & 7)) & 1;
        bad += (got != want);
      }
    }
  return bad;
}
#endif
