/*
 * kem_kat.c — the soak's stress program: the ML-KEM-512 known-answer test (KeyGen, Encaps, Decaps, Decaps of a tampered
 * ciphertext, each compared byte for byte with the FIPS 203 model's output, tests/bench/gen_kem.py) run REPS times
 * under the ROM's random interrupts. It checks itself, and it leaves a signature the host can check without Spike:
 *   sig[0]  0 if every check passed, else the number of the first failing check (as tests/bench/kem_main.c)
 *   sig[1..8]   the shared secret K          sig[9..16]  the implicit-rejection key of the tampered ciphertext
 *   sig[17] repetitions completed            sig[18..31] zero
 * It is loaded and started like any soak program (RUN with the symbol kem_trap as the exception handler: an exception
 * here is a failure, not part of the test). Build: soak.py --kem (board/soak/kem_kat.c + tests/bench's keccak.c, mlkem.c, mlkem_kem.c).
 */
#include <stdint.h>
#include "keccak.h"
#include "kem_data.h"

void kem_keygen(uint8_t *ek, uint8_t *dk, const uint8_t *d, const uint8_t *z);
void kem_encaps(uint8_t *key, uint8_t *c, const uint8_t *ek, const uint8_t *m);
void kem_decaps(uint8_t *key, const uint8_t *dk, const uint8_t *c);

#ifndef REPS
#define REPS 1
#endif

volatile uint32_t sig[32] __attribute__((section(".sig")));

static int same(const uint8_t *a, const uint8_t *b, unsigned n)
{
  for (unsigned i = 0; i < n; i++)
    if (a[i] != b[i])
      return 0;
  return 1;
}

static uint8_t ek[KEM_EK_BYTES], dk[KEM_DK_BYTES], ct[KEM_CT_BYTES], key[32], keyb[32], out[300];

static int one(void)
{
  sha3_256(out, kat_msg, sizeof kat_msg);
  if (!same(out, kat_sha3_256, 32)) return 2;
  shake128(out, 300, kat_msg, sizeof kat_msg);
  if (!same(out, kat_shake128, 300)) return 4;
  kem_keygen(ek, dk, kem_d, kem_z);
  if (!same(ek, kem_ek_expect, KEM_EK_BYTES)) return 6;
  if (!same(dk, kem_dk_expect, KEM_DK_BYTES)) return 7;
  kem_encaps(key, ct, ek, kem_m);
  if (!same(ct, kem_ct_expect, KEM_CT_BYTES)) return 8;
  if (!same(key, kem_key_expect, 32)) return 9;
  kem_decaps(key, dk, ct);
  if (!same(key, kem_key_expect, 32)) return 10;
  kem_decaps(keyb, dk, kem_ct_bad);
  if (!same(keyb, kem_key_bad_expect, 32)) return 11;
  return 0;
}

int main(void)
{
  int bad = 0, done = 0;
  for (int i = 0; i < REPS && !bad; i++) {
    bad = one();
    if (!bad) done++;
  }
  for (int i = 0; i < 8; i++) {
    sig[1 + i]  = key[4 * i] | key[4 * i + 1] << 8 | key[4 * i + 2] << 16 | (uint32_t)key[4 * i + 3] << 24;
    sig[9 + i]  = keyb[4 * i] | keyb[4 * i + 1] << 8 | keyb[4 * i + 2] << 16 | (uint32_t)keyb[4 * i + 3] << 24;
  }
  sig[17] = done;
  sig[0] = bad;
  __asm__ volatile ("csrci mstatus, 8\n\tj ROM_DONE");
  return 0;
}

void kem_trap(void)
{
  sig[0] = 0xDEAD0000u;
  __asm__ volatile ("j ROM_DONE");
}
