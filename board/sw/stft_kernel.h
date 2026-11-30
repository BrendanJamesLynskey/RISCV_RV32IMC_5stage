/*
 * stft_kernel.h — one STFT frame on BRV32P, two ways: plain RV32IMC C and Xbrvdsp.
 *
 * Input: N = 512 raw int16 samples (the newest at the end), a gain shift. Steps (doc/stft_demo.md):
 *   1. gain: saturating left shift
 *   2. window and bit-reversed copy: y[i] = (x[brev(i)] * hann[brev(i)] + 2^14) >> 15, imaginary part 0
 *      (plain: a bit-reversal table; Xbrvdsp: both loads through address generators in bit-reversed mode,
 *       the product by mac and acc.rdh)
 *   3. a 512-point complex radix-2 FFT in Q15, each stage halving (tests/bench/dsp.c's kernels, generalised)
 *      (plain: fft_plain; Xbrvdsp: dmac for the twiddle product, radd16/rsub16 for the butterfly outputs)
 *   4. magnitude (alpha-max-beta-min), level 16*log2(m), display byte, peak bin and frequency (shared code)
 * The two builds give the same bytes. fpga/audio/model/stft_model.py is the integer model of all of it.
 * Mutants for the tests (-DMUT_NOBITREV, -DMUT_NOWINDOW, -DMUT_NOSAT, -DMUT_OVERFLOW) must make the tests fail.
 */
#ifndef STFT_KERNEL_H
#define STFT_KERNEL_H
#include <stdint.h>
#include "stft_tables.h"

#define N STFT_N
#ifdef STFT_MARKS
#define PHMARK(n) __asm__ volatile ("slti zero, zero, %0" :: "i" (n) : "memory")
#else
#define PHMARK(n) ((void)0)
#endif

#ifdef STFT_NO_CYCLES    /* the lockstep test: Spike's mcycle is not the core's, and a cycle count held in a saved register would differ */
static inline uint32_t rd_cycle_k(void) { return 0; }
#else
static inline uint32_t rd_cycle_k(void) { uint32_t v; __asm__ volatile ("csrr %0, mcycle" : "=r"(v)); return v; }
#endif

/* ---- Xbrvdsp intrinsics (as tests/bench/dsp.c) ---- */
#define AR_SET(n, p)  __asm__ volatile (".insn r CUSTOM_1, 0, 0, x" #n ", %0, x0" :: "r" (p) : "memory")
#define AR_CFG(n, s)  __asm__ volatile (".insn r CUSTOM_1, 0, 1, x" #n ", %0, x0" :: "r" (s))
#define AR_MODE(n, m) __asm__ volatile (".insn r CUSTOM_1, 0, 3, x" #n ", %0, x0" :: "r" (m))
#define LH_A(r, n)    __asm__ volatile (".insn i CUSTOM_1, 1, %0, x0, " #n : "=r" (r) :: "memory")
static inline void acc_set(int32_t a) { __asm__ volatile (".insn r CUSTOM_0, 0, 4, x0, %0, x0" :: "r" (a)); }
static inline void mac(int32_t a, int32_t b) { __asm__ volatile (".insn r CUSTOM_0, 0, 0, x0, %0, %1" :: "r" (a), "r" (b)); }
static inline void dmac(int32_t a, int32_t b) { __asm__ volatile (".insn r CUSTOM_0, 0, 1, x0, %0, %1" :: "r" (a), "r" (b)); }
static inline int32_t acc_rdh15(void) { int32_t r; __asm__ volatile (".insn r CUSTOM_0, 2, 0, %0, x0, x15" : "=r" (r)); return r; }
static inline uint32_t pk16(int32_t hi, int32_t lo) { uint32_t r; __asm__ (".insn r CUSTOM_0, 4, 4, %0, %1, %2" : "=r" (r) : "r" (hi), "r" (lo)); return r; }
static inline uint32_t radd16(uint32_t a, uint32_t b) { uint32_t r; __asm__ (".insn r CUSTOM_0, 4, 2, %0, %1, %2" : "=r" (r) : "r" (a), "r" (b)); return r; }
static inline uint32_t rsub16(uint32_t a, uint32_t b) { uint32_t r; __asm__ (".insn r CUSTOM_0, 4, 3, %0, %1, %2" : "=r" (r) : "r" (a), "r" (b)); return r; }

static inline int32_t sat16_(int32_t v) { return v > 32767 ? 32767 : v < -32768 ? -32768 : v; }
static inline uint32_t cpack(int32_t re, int32_t im) { return ((uint32_t)im << 16) | ((uint32_t)re & 0xFFFF); }

/* 1. gain: x[i] = sat16(raw[i] << g) */
__attribute__((noipa)) void stft_gain(int16_t *x, const int16_t *raw, int g)
{
  for (int i = 0; i < N; i++) {
    int32_t v = (int32_t)raw[i] << g;
#ifdef MUT_NOSAT
    x[i] = (int16_t)v;
#else
    x[i] = (int16_t)sat16_(v);
#endif
  }
}

/* 2. window and bit-reversed copy. x: 512 int16, aligned to 1024 bytes (the Xbrvdsp loads need it) */
__attribute__((noipa)) void stft_win_plain(uint32_t *y, const int16_t *x)
{
  for (int i = 0; i < N; i++) {
#ifdef MUT_NOBITREV
    int j = i;
#else
    int j = stft_brev[i];
#endif
#ifdef MUT_NOWINDOW
    y[i] = (uint32_t)(uint16_t)x[j];
#else
    y[i] = (uint32_t)(uint16_t)((x[j] * stft_hann[j] + (1 << 14)) >> 15);
#endif
  }
}

__attribute__((noipa)) void stft_win_dsp(uint32_t *y, const int16_t *x)
{
  AR_SET(0, x);  AR_CFG(0, N / 2 * 2);          /* stride: half the buffer, in bytes (halfwords) */
  AR_SET(1, stft_hann);  AR_CFG(1, N / 2 * 2);
#ifndef MUT_NOBITREV
  AR_MODE(0, 1);  AR_MODE(1, 1);
#else
  AR_CFG(0, 2);  AR_CFG(1, 2);
#endif
  for (int i = 0; i < N; i++) {
    int32_t a, w;
    LH_A(a, 0);
    LH_A(w, 1);
#ifdef MUT_NOWINDOW
    y[i] = (uint32_t)a & 0xFFFF;
#else
    acc_set(0);
    mac(a, w);
    y[i] = (uint32_t)acc_rdh15() & 0xFFFF;
#endif
  }
  AR_MODE(0, 0);  AR_MODE(1, 0);
}

/* 3. the FFT: log2(N) stages, each output halved */
__attribute__((noipa)) void fft_plain(uint32_t *y, int n)
{
  for (int len = 2, step = n / 2; len <= n; len <<= 1, step >>= 1) {
    int half = len >> 1;
    for (int s = 0; s < n; s += len)
      for (int j = 0; j < half; j++) {
        int32_t wr = stft_twr[j * step], wi = stft_twi[j * step];
        uint32_t a = y[s + j], b = y[s + j + half];
        int32_t ar = (int16_t)a, ai = (int16_t)(a >> 16);
        int32_t br = (int16_t)b, bi = (int16_t)(b >> 16);
        int32_t tr = sat16_((br * wr - bi * wi + (1 << 14)) >> 15);
        int32_t ti = sat16_((br * wi + bi * wr + (1 << 14)) >> 15);
#ifdef MUT_OVERFLOW
        y[s + j]        = cpack(ar + tr, ai + ti);
        y[s + j + half] = cpack(ar - tr, ai - ti);
#else
        y[s + j]        = cpack((ar + tr) >> 1, (ai + ti) >> 1);
        y[s + j + half] = cpack((ar - tr) >> 1, (ai - ti) >> 1);
#endif
      }
  }
}

__attribute__((noipa)) void fft_dsp(uint32_t *y, int n)
{
  for (int len = 2, step = n / 2; len <= n; len <<= 1, step >>= 1) {
    int half = len >> 1;
    for (int s = 0; s < n; s += len)
      for (int j = 0; j < half; j++) {
        uint32_t a = y[s + j], b = y[s + j + half];
        acc_set(0);
        dmac(b, stft_wa[j * step]);
        int32_t tr = acc_rdh15();
        acc_set(0);
        dmac(b, stft_wb[j * step]);
        uint32_t t = pk16(acc_rdh15(), tr);
        y[s + j]        = radd16(a, t);
        y[s + j + half] = rsub16(a, t);
      }
  }
}

/* 4. magnitude, level, display byte (shared by both builds) */
static inline int32_t tdiv_(int32_t a, int32_t b) { return a / b; }   /* C truncates toward zero, as the model's tdiv */

static inline uint32_t mag_(int32_t re, int32_t im)
{
  uint32_t a = re < 0 ? -re : re, b = im < 0 ? -im : im;
  uint32_t mx = a > b ? a : b, mn = a > b ? b : a;
  return (mx * 246u + mn * 102u + 128u) >> 8;
}

static inline int level_(uint32_t m)
{
  if (m == 0) return 0;
  int e = 0;
  uint32_t t = m;
  if (t >> 8) { t >>= 8; e += 8; }
  if (t >> 4) { t >>= 4; e += 4; }
  if (t >> 2) { t >>= 2; e += 2; }
  if (t >> 1) { e += 1; }
  int idx = (e >= 5 ? (m >> (e - 5)) : (m << (5 - e))) & 31;
  return 16 * e + stft_logtab[idx];
}

typedef struct { int peak_bin, peak_hz, peak_level; } stft_peak_t;

__attribute__((noipa)) void stft_mag(const uint32_t *y, uint8_t *d, stft_peak_t *pk)
{
  uint32_t mags[STFT_NBINS];
  int L[STFT_NBINS];
  int k = 2;
  for (int i = 0; i < STFT_NBINS; i++) {
    uint32_t w = y[i];
    mags[i] = mag_((int16_t)w, (int16_t)(w >> 16));
    L[i] = level_(mags[i]);
    int v = ((L[i] - 16) * 85) >> 6;
    d[i] = v < 0 ? 0 : v > 255 ? 255 : v;
    if (i > 2 && mags[i] > mags[k]) k = i;
  }
  int a = L[k - 1], b = L[k], c = (k + 1 < STFT_NBINS) ? L[k + 1] : L[k];
  int den = a - 2 * b + c;
  int dl = den == 0 ? 0 : tdiv_(128 * (a - c), den);
  if (dl > 128) dl = 128;
  if (dl < -128) dl = -128;
  pk->peak_bin = k;
  pk->peak_level = L[k];
  pk->peak_hz = (int)(((uint32_t)(k * 256 + dl) * 39063u) >> 17);
}

/* One frame. ph[0..3]: cycles for gain, window+copy, FFT, magnitudes. */
static uint32_t stft_y[N] __attribute__((aligned(2048)));
static int16_t  stft_x[N] __attribute__((aligned(1024)));

__attribute__((noipa)) void stft_frame(const int16_t *raw, int g, int dsp, uint8_t *d, stft_peak_t *pk, uint32_t *ph)
{
  uint32_t t0 = rd_cycle_k();
  PHMARK(10);
  stft_gain(stft_x, raw, g);
  uint32_t t1 = rd_cycle_k();
  PHMARK(11);
  if (dsp) stft_win_dsp(stft_y, stft_x); else stft_win_plain(stft_y, stft_x);
  uint32_t t2 = rd_cycle_k();
  PHMARK(12);
  if (dsp) fft_dsp(stft_y, N); else fft_plain(stft_y, N);
  uint32_t t3 = rd_cycle_k();
  PHMARK(13);
  stft_mag(stft_y, d, pk);
  uint32_t t4 = rd_cycle_k();
  PHMARK(14);
  ph[0] = t1 - t0; ph[1] = t2 - t1; ph[2] = t3 - t2; ph[3] = t4 - t3;
}
#endif
