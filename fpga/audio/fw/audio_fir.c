/*
 * audio_fir.c — the audio demo's FIR, as one sample loop with two kernels:
 * plain RV32IMC C, and Xbrvdsp (aligned word loads from the address
 * generators and dmac.lp, two taps per instruction, the loop in hardware).
 *
 * The sample loop is what the demo runs per sample from the decimator's FIFO:
 * put the new sample into a ring (written twice, TAPS apart, so that the last
 * TAPS samples are always contiguous), filter, store the output. Here the
 * samples come from a table (a synthetic PDM tone decimated by the CIC model,
 * gen_audio_data.py) in place of the FIFO, so the loop's cycles are the
 * filter's plus the ring bookkeeping. The same table and loop run both
 * kernels; the outputs must match the expected values bit for bit.
 *
 * Marks (bench.h): 0/1 the plain kernel's first run (cold caches), 2/3 its
 * second, 4/5 and 6/7 the same for Xbrvdsp. main returns 0 if every output
 * matches, else a code for the first failure.
 */
#include <stdint.h>
#include "bench.h"
#include "audio_data.h"

#define AR_SET(n, p)  __asm__ volatile (".insn r CUSTOM_1, 0, 0, x" #n ", %0, x0" :: "r" (p) : "memory")
#define AR_CFG(n, s)  __asm__ volatile (".insn r CUSTOM_1, 0, 1, x" #n ", %0, x0" :: "r" (s))
#define ACC_SET0()    __asm__ volatile (".insn r CUSTOM_0, 0, 4, x0, x0, x0")

static inline int32_t acc_rdh15(void)        /* sat16((acc + 2^14) >> 15) */
{
  int32_t r;
  __asm__ volatile (".insn r CUSTOM_0, 2, 0, %0, x0, x15" : "=r" (r));
  return r;
}

/* count x (x0, h0, x1, h1): four taps per pass, the loop closed by dmac.lp
   (as dmac_pairs_lp in tests/bench/dsp.c) */
static inline void dmac_pairs_lp(int count)
{
  __asm__ volatile (
    ".balign 4\n\t"
    ".insn i CUSTOM_1, 6, x0, %0, 0\n\t"          /* lp.setup count */
    ".insn i CUSTOM_1, 2, t0, x0, 0\n\t"          /* lw.a t0, ar0 */
    ".insn i CUSTOM_1, 2, t1, x0, 1\n\t"          /* lw.a t1, ar1 */
    ".insn i CUSTOM_1, 2, t2, x0, 0\n\t"
    ".insn i CUSTOM_1, 2, t3, x0, 1\n\t"
    ".insn r CUSTOM_0, 0, 1, x0, t0, t1\n\t"      /* dmac */
    ".insn r CUSTOM_0, 0, 0x41, x0, t2, t3"        /* dmac.lp: end of the body */
    :: "r" (count) : "t0", "t1", "t2", "t3", "memory");
}

enum { PLAIN, DSP };

static int16_t ring[2 * AUDIO_TAPS + 4] __attribute__((aligned(4)));
static int16_t hs[AUDIO_TAPS + 4] __attribute__((aligned(4)));    /* (0, h[0..], 0 0 0): see below */
static int16_t out[AUDIO_N];

/* y = sat16((sum h[k] w[k] + 2^14) >> 15); w = the TAPS newest samples, oldest first */
static inline int16_t fir_plain(const int16_t *w, int p)
{
  (void)p;
  int32_t acc = 1 << 14;
  for (int k = 0; k < AUDIO_TAPS; k++)
    acc += (int32_t)audio_h[k] * w[k];
  acc >>= 15;
  if (acc > 32767) acc = 32767;
  if (acc < -32768) acc = -32768;
  return (int16_t)acc;
}

/* The window starts at ring[p]. dmac wants word-aligned pairs: for odd p start one
   sample early (at the aligned ring[p-1]) against hs, the taps shifted by one, so the
   extra products are with zeros (the same trick as fir_q15_dmac in tests/bench/dsp.c). */
static inline int16_t fir_dsp(const int16_t *w, int p)
{
  int odd = p & 1;
  AR_SET(0, w - odd);
  AR_SET(1, odd ? hs : audio_h);
  ACC_SET0();
  dmac_pairs_lp(AUDIO_TAPS / 4 + odd);
  return (int16_t)acc_rdh15();
}

/* the one sample loop; the kernel is a compile-time constant in each copy */
static inline __attribute__((always_inline)) void sample_loop(const int kernel)
{
  int w = 0;
  for (int i = 0; i < 2 * AUDIO_TAPS + 4; i++) ring[i] = 0;   /* all of it: the odd-start window reads the pad */
  for (int n = 0; n < AUDIO_N; n++) {
    ring[w] = audio_x[n];                          /* the sample from the FIFO */
    ring[w + AUDIO_TAPS] = audio_x[n];
    w = (w + 1 == AUDIO_TAPS) ? 0 : w + 1;         /* the oldest sample is now at w */
    out[n] = kernel == DSP ? fir_dsp(ring + w, w) : fir_plain(ring + w, w);
  }
}

__attribute__((noipa)) void run_plain(void) { sample_loop(PLAIN); }
__attribute__((noipa)) void run_dsp(void)   { sample_loop(DSP); }

static int check(void)
{
  for (int n = 0; n < AUDIO_N; n++)
    if (out[n] != audio_expect[n]) return n + 1;
  return 0;
}

int main(void)
{
  int bad;
  hs[0] = 0;
  for (int k = 0; k < AUDIO_TAPS; k++) hs[k + 1] = audio_h[k];
  hs[AUDIO_TAPS + 1] = hs[AUDIO_TAPS + 2] = hs[AUDIO_TAPS + 3] = 0;
  AR_CFG(0, 4);
  AR_CFG(1, 4);

  for (int r = 0; r < 2; r++) {
    for (int n = 0; n < AUDIO_N; n++) out[n] = 0;
    BENCH_MARK(r ? 2 : 0);
    run_plain();
    BENCH_MARK(r ? 3 : 1);
    if ((bad = check())) return 100 + bad;
  }
  for (int r = 0; r < 2; r++) {
    for (int n = 0; n < AUDIO_N; n++) out[n] = 0;
    BENCH_MARK(r ? 6 : 4);
    run_dsp();
    BENCH_MARK(r ? 7 : 5);
    if ((bad = check())) return 400 + bad;
  }
  return 0;
}
