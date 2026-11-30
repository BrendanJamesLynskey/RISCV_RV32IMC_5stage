/* masked_host_test.c — host check of the masked Decaps (mlkem_masked.inc): no simulation, gcc only.
   Built by run_masked.sh HOST=1 as one translation unit with mlkem_kem.c so it can reach the static helpers.
     1. the decode: every x in [0, q), split in random shares, gives the bit the plain rule gives, for 
        many random splits (the sharing never changes the answer);
     2. masked_cbd against sample_cbd, for eta 2 and 3, on random byte strings and random splits;
     3. Decaps on every vector of the file (gen_masked_vectors.py): the masked result equals the expected key
        and equals the unmasked kem_decaps, with several different mask seeds each. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "mlkem_kem.c"

static uint32_t rs = 12345;
static uint32_t rnd(void) { rs = rs * 1664525u + 1013904223u; return rs >> 8; }

int main(int argc, char **argv)
{
  int bad = 0;
  prng_t rng;
  mask_host_seed = 7;
  if (prng_seed(&rng)) return 1;

  /* 1 */
  for (unsigned x = 0; x < Q; x++)
    for (unsigned rep = 0; rep < 4; rep++) {
      uint32_t a = prng_q(&rng), b = (x + Q - a) % Q;
      sh_t o = decode_bit(a, b, &rng);
      unsigned want = (x >= 833 && x <= 2496);
      if (((o.a ^ o.b) & 1) != want) { if (!bad++) printf("decode x=%u wrong\n", x); }
    }
  printf("decode: %u values x 4 splits: %s\n", Q, bad ? "FAIL" : "pass");

  /* 2 */
  for (unsigned eta = 2; eta <= 3; eta++)
    for (unsigned rep = 0; rep < 20; rep++) {
      uint8_t b0[192], b1[192], b[192];
      coef_t f0[N], f1[N], f[N];
      for (unsigned i = 0; i < 64 * eta; i++) { b0[i] = rnd(); b1[i] = rnd(); b[i] = b0[i] ^ b1[i]; }
      masked_cbd(f0, f1, b0, b1, eta, &rng);
      sample_cbd(f, b, eta);
      for (unsigned i = 0; i < N; i++)
        if ((unsigned)(f0[i] + f1[i]) % Q != (unsigned)f[i] % Q) { if (!bad++) printf("cbd eta=%u i=%u wrong\n", eta, i); }
    }
  printf("masked_cbd: eta 2, 3 x 20 random inputs: %s\n", bad ? "FAIL" : "pass");

  /* 3 */
  if (argc > 1) {
    FILE *f = fopen(argv[1], "rb");
    static uint8_t dk[KEM_DK_BYTES], c[KEM_CT_BYTES], k[32], key[32], key2[32];
    unsigned n = 0, words = 0;
    if (!f) return 2;
    while (fread(dk, 1, KEM_DK_BYTES, f) == KEM_DK_BYTES && fread(c, 1, KEM_CT_BYTES, f) == KEM_CT_BYTES &&
           fread(k, 1, 32, f) == 32) {
      kem_decaps(key2, dk, c);
      if (memcmp(key2, k, 32)) { printf("vector %u: unmasked Decaps differs from the file\n", n); bad++; }
      for (unsigned seed = 1; seed <= 3; seed++) {
        mask_host_seed = 1000 * n + seed;
        if (kem_dk_share_g(dk) || kem_decaps_masked_g(key, c) || memcmp(key, k, 32)) {
          printf("vector %u seed %u: masked Decaps wrong\n", n, seed);
          bad++;
        }
        words = mask_words_used;
      }
      n++;
    }
    printf("masked Decaps: %u vectors x 3 mask seeds: %s (random words per Decaps: %u)\n", n, bad ? "FAIL" : "pass", words);
  }
  return bad != 0;
}
