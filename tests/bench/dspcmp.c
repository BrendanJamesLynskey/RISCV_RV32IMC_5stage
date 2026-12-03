/*
 * dspcmp.c — the DSP comparison (doc/dsp_vs_standard.md): the same four
 * kernels (FIR, energy, biquad, FFT) as RV32IM fixed point, as Xbrvdsp fixed
 * point, and as float32.
 *
 * Two builds (tests/bench/run_dspcmp.sh):
 *   FIXED=1, -march=rv32imac: dsp.c's fixed-point kernels (plain C and
 *     Xbrvdsp) and the float32 kernels through libgcc's soft float; run on
 *     the RTL, and in lockstep on Spike. Every result is checked: the fixed
 *     point against gen_data.py, the float32 bit for bit against
 *     gen_dspcmp.py's model.
 *   FIXED=0, -march=rv32imafc -mabi=ilp32f: the float32 kernels only, on
 *     hardware float; run on Spike for instruction counts (there is no FPU in
 *     the RTL). Results are checked to a tolerance (GCC fuses a * b + c into
 *     fmadd.s, which rounds once), and gen_dspcmp.py reads them from Spike's
 *     log for the accuracy table.
 *
 * Each fixed-point kernel runs twice, cold then warm; the warm run sits
 * between BENCH_MARK(m) and BENCH_MARK(m + 1). The float32 kernels are warmed
 * by a short call instead (below). main returns 0 if every result
 * matches, else the number of the first failing check.
 */
#include <stdint.h>
#include "bench.h"
#include "dspcmp.h"
#include "dspcmp_data.h"

#if FIXED
/* dsp.c's kernels and data; its main is renamed, and the linker drops it
   (--gc-sections) together with everything only it calls */
#define main dsp_bench_main
#include "dsp.c"
#undef main
#endif

#define FP(a) ((const float *)(a##_bits))

#if FIXED
/* Not memcmp: there is no C library */
static int same(const void *a, const void *b, int bytes)
{
  const uint8_t *p = a, *q = b;
  int ok = 1;
  for (int i = 0; i < bytes; i++)
    ok &= p[i] == q[i];
  return ok;
}
#endif

/* The outputs: global, so gen_dspcmp.py finds them by name in the F build */
float fir_yf[64];
float energy_yf[1];
float biquad_yf[256];
cf32 fft_yf[64];

static int f32_eq(float *a, const uint32_t *e, int n)
{
  int ok = 1;
  for (int i = 0; i < n; i++) {
#if FIXED
    union { float f; uint32_t u; } v = { a[i] };
    ok &= v.u == e[i];                       /* soft float: bit for bit */
#else
    union { uint32_t u; float f; } w = { e[i] };
    float d = a[i] - w.f, m = w.f < 0 ? -w.f : w.f;
    ok &= (d < 0 ? -d : d) <= 1e-5f * (1.0f + m);   /* fmadd may round differently */
#endif
    a[i] = 0;
  }
  return ok;
}

/* Run cold, then warm between markers m and m + 1 */
#undef WARM
#define WARM(m, setup, run, ok, fail)           \
  for (int r = 0; r < 2; r++) {                 \
    setup;                                      \
    if (r) BENCH_MARK(m);                       \
    run;                                        \
    if (r) BENCH_MARK((m) + 1);                 \
    if (!(ok)) return fail;                     \
  }

int main(void)
{
  const uint32_t en_expect = ENERGY_F_EXPECT;

#if FIXED
  static int16_t by[BIQUAD_N];
  static uint32_t fy[FFT_N];
  int64_t e;
  int i;

  /* RV32IM fixed point, plain C */
  WARM(200, for (i = 0; i < FIR_OUTS; i++) fir_y[i] = 0,
       fir_q15(fir_x, fir_h, fir_y, FIR_OUTS, FIR_TAPS), fir_ok(), 2);
  WARM(202, , e = energy_q15(energy_x, ENERGY_N), e == energy_expect, 3);
  WARM(204, for (i = 0; i < BIQUAD_N; i++) by[i] = biquad_x[i],
       biquad_q14(by, biquad_c, BIQUAD_N, 2), same(by, biquad_expect, sizeof by), 4);
  for (int r = 0; r < 2; r++) {
    if (r) BENCH_MARK(206);
    fft_bitrev(fy, fft_x, FFT_N);
    if (r) BENCH_MARK(207);
    if (r) BENCH_MARK(208);
    fft_stages(fy, FFT_N);
    if (r) BENCH_MARK(209);
    if (!same(fy, fft_expect, sizeof fy)) return 5;
  }

  /* Xbrvdsp fixed point: the fastest kernel of each (doc/dsp_extension.md) */
  WARM(210, for (i = 0; i < FIR_OUTS; i++) fir_y[i] = 0,
       fir_q15_lp(fir_x, fir_h, fir_y, FIR_OUTS, FIR_TAPS), fir_ok(), 6);
  WARM(212, , e = energy_q15_lp(energy_x, ENERGY_N), e == energy_expect, 7);
  WARM(214, for (i = 0; i < BIQUAD_N; i++) by[i] = biquad_x[i],
       biquad_q14_mac(by, biquad_c, BIQUAD_N, 2), same(by, biquad_expect, sizeof by), 8);
  for (int r = 0; r < 2; r++) {
    if (r) BENCH_MARK(216);
    fft_bitrev_agu(fy, fft_x, FFT_N);
    if (r) BENCH_MARK(217);
    if (r) BENCH_MARK(218);
    fft_stages_packed(fy, FFT_N);
    if (r) BENCH_MARK(219);
    if (!same(fy, fft_expect, sizeof fy)) return 9;
  }
  /* The MAC alone (no address generators, no hardware loop), for context */
  WARM(230, for (i = 0; i < FIR_OUTS; i++) fir_y[i] = 0,
       fir_q15_mac(fir_x, fir_h, fir_y, FIR_OUTS, FIR_TAPS), fir_ok(), 10);
  WARM(232, , e = energy_q15_mac(energy_x, ENERGY_N), e == energy_expect, 11);
#endif

  /* float32: soft float (FIXED=1) or hardware F (FIXED=0). Soft float is
     slow to simulate, so its warm-up before each measured run is a short
     call (it brings the kernel and libgcc into the I-cache and trains the
     branch predictor), and the inputs are read once to bring them into the
     D-cache; then the full-size run is measured once and checked. The F
     build (on Spike, cheap) warms up as the fixed point does, with a
     full-size run: WU(full, short) is the warm-up's size. */
#if FIXED
#define WU(full, short) (short)
#else
#define WU(full, short) (full)
#endif
  static volatile uint32_t sink __attribute__((used));
  uint32_t t = 0;
  for (int k = 0; k < 79; k++) t += fir_xf_bits[k];
  for (int k = 0; k < 16; k++) t += fir_hf_bits[k];
  for (int k = 0; k < 256; k++) t += energy_xf_bits[k];
  for (int k = 0; k < 10; k++) t += biquad_cf_bits[k];
  for (int k = 0; k < 128; k++) t += fft_xf_bits[k] + fft_wf_bits[k & 63];
  sink = t;

  fir_f32(FP(fir_xf), FP(fir_hf), fir_yf, WU(64, 2), 16);
  BENCH_MARK(220);
  fir_f32(FP(fir_xf), FP(fir_hf), fir_yf, 64, 16);
  BENCH_MARK(221);
  if (!f32_eq(fir_yf, fir_yf_expect_bits, 64)) return 12;

  energy_yf[0] = energy_f32(FP(energy_xf), WU(256, 8));
  BENCH_MARK(222);
  energy_yf[0] = energy_f32(FP(energy_xf), 256);
  BENCH_MARK(223);
  if (!f32_eq(energy_yf, &en_expect, 1)) return 13;

  biquad_f32(biquad_yf, FP(biquad_cf), WU(256, 8), 2);
  for (int k = 0; k < 256; k++) biquad_yf[k] = FP(biquad_xf)[k];
  BENCH_MARK(224);
  biquad_f32(biquad_yf, FP(biquad_cf), 256, 2);
  BENCH_MARK(225);
  if (!f32_eq(biquad_yf, biquad_yf_expect_bits, 256)) return 14;

  fft_bitrev_f32(fft_yf, (const cf32 *)fft_xf_bits, 64);
  fft_stages_f32(fft_yf, (const cf32 *)fft_wf_bits, WU(64, 4));
  BENCH_MARK(226);
  fft_bitrev_f32(fft_yf, (const cf32 *)fft_xf_bits, 64);
  BENCH_MARK(227);
  BENCH_MARK(228);
  fft_stages_f32(fft_yf, (const cf32 *)fft_wf_bits, 64);
  BENCH_MARK(229);
  if (!f32_eq((float *)fft_yf, fft_yf_expect_bits, 128)) return 15;

  /* The checks clear the outputs: run each once more, unchecked, so the
     results are the last values stored (gen_dspcmp.py reads the F build's
     from Spike's log); the soft-float build needs no second run */
#if !FIXED
  fir_f32(FP(fir_xf), FP(fir_hf), fir_yf, 64, 16);
  energy_yf[0] = energy_f32(FP(energy_xf), 256);
  for (int k = 0; k < 256; k++) biquad_yf[k] = FP(biquad_xf)[k];
  biquad_f32(biquad_yf, FP(biquad_cf), 256, 2);
  fft_bitrev_f32(fft_yf, (const cf32 *)fft_xf_bits, 64);
  fft_stages_f32(fft_yf, (const cf32 *)fft_wf_bits, 64);
#endif
  return 0;
}
