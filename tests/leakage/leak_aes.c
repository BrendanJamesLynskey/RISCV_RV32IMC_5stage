/* leak_aes.c — the AES-128 first-round window on the core's Zkne code (doc/leakage_assessment.md), target 4.
   Window: XOR the round-0 key into the plaintext words, then one round of aes32esmi (the first-round S-box,
   ShiftRows and MixColumns of aes_zk.c). The key is fixed; the fixed-vs-random classes are on the plaintext.
   No masked AES exists on this core, so this window is assessed unmasked only: it is the baseline for the
   key-recovery demonstration. */
#include <stdint.h>
#include "bench.h"
#include "leak_data.h"

#define ESMI(t, s, bs) __asm__ ("aes32esmi %0, %0, %1, " #bs : "+r" (t) : "r" (s))
#define ROUND(OP, k)                                                  \
  t0 = k[0]; OP(t0, s0, 0); OP(t0, s1, 1); OP(t0, s2, 2); OP(t0, s3, 3); \
  t1 = k[1]; OP(t1, s1, 0); OP(t1, s2, 1); OP(t1, s3, 2); OP(t1, s0, 3); \
  t2 = k[2]; OP(t2, s2, 0); OP(t2, s3, 1); OP(t2, s0, 2); OP(t2, s1, 3); \
  t3 = k[3]; OP(t3, s3, 0); OP(t3, s0, 1); OP(t3, s1, 2); OP(t3, s2, 3)

static const uint32_t rk0[4] = { 0x16157E2Bu, 0xA6D2AE28u, 0x8815F7ABu, 0x3C4FCF09u };   /* the FIPS 197 key */
static const uint32_t rk1[4] = { 0x17FEFAA0u, 0xB12C5488u, 0x39B9A323u, 0x05F66C2Au };   /* round-1 key words */
static uint32_t pt[4];
volatile uint32_t leak_aes_sink[4];

static uint32_t sm(uint32_t *s)
{
  uint32_t z = (*s += 0x9E3779B9u);
  z = (z ^ (z >> 16)) * 0x85EBCA6Bu;
  z = (z ^ (z >> 13)) * 0xC2B2AE35u;
  return z ^ (z >> 16);
}

__attribute__((noinline))
static void aes_window(void)
{
  uint32_t s0 = pt[0] ^ rk0[0], s1 = pt[1] ^ rk0[1], s2 = pt[2] ^ rk0[2], s3 = pt[3] ^ rk0[3];
  uint32_t t0, t1, t2, t3;
  ROUND(ESMI, rk1);
  leak_aes_sink[0] = t0; leak_aes_sink[1] = t1; leak_aes_sink[2] = t2; leak_aes_sink[3] = t3;
}

int main(void)
{
  for (unsigned t = 0; t < LEAK_N; t++) {
    uint32_t cls = leak_tab[t][0], s = leak_tab[t][1];
    for (unsigned i = 0; i < 4; i++) {
      uint32_t r = sm(&s);
      pt[i] = cls ? r : 0xDA39A3EEu + i * 0x01010101u;            /* class 0: the fixed plaintext */
    }
    BENCH_MARK(1);
    aes_window();
    BENCH_MARK(2);
  }
  return 0;
}
