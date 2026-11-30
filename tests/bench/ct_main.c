/*
 * ct_main.c — one ML-KEM-512 Decaps on the core, for the constant-time study
 * (doc/constant_time.md). One case per program, chosen at build time, so every
 * run starts from the same cold core (caches, branch predictor):
 *
 *   -DCT_POS=<byte> -DCT_XOR=<mask>   Decaps of the model's valid ciphertext
 *                                     with ct[CT_POS] ^= CT_XOR (CT_XOR=0: valid)
 *   -DCT_WARM=1                       one untimed Decaps of the valid
 *                                     ciphertext first (warm caches)
 *
 * Marker 0/1 brackets the Decaps; the testbench's +marks= file has its cycles.
 * ON THE BOARD the same bracket reads mcycle (or the Zihpm counters) instead:
 * ct_cycles_begin()/ct_cycles_end() are the hook (CT_BOARD_COUNTERS).
 * Keccak-f markers 10/11 come from keccak.c as in kem_main.c.
 *
 * (The case sits in a volatile data word, so all cases run identical code.)
 *
 * Result: 0 if the key is right (K for the valid ciphertext; for a tampered
 * one, a key that is not K and, for the model's own tamper, J(z || c')).
 * With -DKEM_LEAKY_COMPARE the build uses the deliberately leaky compare.
 */
#include <stdint.h>
#include "keccak.h"
#include "kem_data.h"
#ifdef __riscv
#include "bench.h"
#else
#define BENCH_MARK(n) do {} while (0)
#endif

#ifndef CT_POS
#define CT_POS 0
#endif
#ifndef CT_XOR
#define CT_XOR 0
#endif
/* CT_POS = CT_RANDOM: replace the whole ciphertext (seed CT_XOR), so the recovered
   message m' is a different one: a low-bit flip is within the decryption noise and
   leaves m' unchanged, so every internal value is then equal to the valid case's */
#define CT_RANDOM 0xFFFFu
#ifndef CT_WARM
#define CT_WARM 0
#endif

#ifdef CT_BOARD_COUNTERS
static inline uint32_t rdcycle32(void) { uint32_t v; __asm__ volatile ("csrr %0, mcycle" : "=r"(v)); return v; }
volatile uint32_t ct_cycles_result;
static uint32_t ct_t0;
#define ct_cycles_begin() (ct_t0 = rdcycle32())
#define ct_cycles_end()   (ct_cycles_result = rdcycle32() - ct_t0)
#else
#define ct_cycles_begin() BENCH_MARK(0)
#define ct_cycles_end()   BENCH_MARK(1)
#endif

void kem_decaps(uint8_t *key, const uint8_t *dk, const uint8_t *c);
#ifdef KEM_MASKED                       /* mlkem_masked.inc: the masked Decaps (doc/masked_mlkem.md) */
int kem_dk_share_g(const uint8_t *dk);
int kem_decaps_masked_g(uint8_t *key, const uint8_t *c);
#endif

static uint8_t ct[KEM_CT_BYTES], key[32];

/* the case is data, not an immediate: the code of every case is byte for byte the
   same, so no case differs in alignment or layout (a 0x5A immediate does not fit
   a compressed xori and moved the code, which alone changed the cycles) */
static volatile uint32_t ct_case[2] = { CT_POS + 0x100, CT_XOR + 0x100 };   /* never zero: stays in .data, not .bss */

static int same(const uint8_t *a, const uint8_t *b, unsigned n)
{
  for (unsigned i = 0; i < n; i++)
    if (a[i] != b[i])
      return 0;
  return 1;
}

int main(void)
{
  for (unsigned i = 0; i < KEM_CT_BYTES; i++)
    ct[i] = kem_ct_expect[i];
#if CT_WARM
  kem_decaps(key, kem_dk_expect, ct);
#endif
  const uint32_t pos = ct_case[0] - 0x100, xr = ct_case[1] - 0x100;
  /* every case runs the same instructions before the timed Decaps (the garbage fill always
     runs, a mask picks it or the valid ciphertext), so the core's state going in is the same
     and only data differ: a first version ran the fill only for the random cases, and those
     were 1 cycle off, from the predictor's state, not from the data */
  {
    uint32_t seed = xr;
    const uint32_t sel32 = 0u - (uint32_t)(pos == CT_RANDOM);           /* all ones for a garbage ciphertext */
    const uint8_t sel = (uint8_t)sel32;
    for (unsigned i = 0; i < KEM_CT_BYTES; i++) {
      seed = (1103515245u * seed + 12345u) & 0x7FFFFFFFu;               /* the LCG of gen_data.py, seed xr */
      ct[i] = (uint8_t)((ct[i] & ~sel) | ((uint8_t)(seed >> 16) & sel));
    }
    ct[pos & ~sel32] ^= (uint8_t)(xr & ~sel32);                         /* the flip (nothing for a garbage one) */
  }
#ifdef KEM_MASKED
  if (kem_dk_share_g(kem_dk_expect))      /* provisioning: once per key, outside the timed Decaps */
    return 4;
  ct_cycles_begin();
  if (kem_decaps_masked_g(key, ct))
    return 4;
  ct_cycles_end();
#else
  ct_cycles_begin();
  kem_decaps(key, kem_dk_expect, ct);
  ct_cycles_end();
#endif
  if (xr == 0)
    return same(key, kem_key_expect, 32) ? 0 : 1;
  if (same(key, kem_key_expect, 32))
    return 2;                                 /* a tampered ct must not give K */
  if (pos == 100 && xr == 0x5A && !same(key, kem_key_bad_expect, 32))
    return 3;
  return 0;
}
