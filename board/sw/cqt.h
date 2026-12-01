/*
 * cqt.h — the constant-Q view: 12 bins per octave, 5 octaves from A2 (110 Hz), 60 bins to 3322 Hz.
 *
 * Brown-Puckette: one 512-point FFT per octave, then a sparse spectral kernel (155 complex coefficients for the
 * 12 bins, the same for every octave because each octave is decimated by two from the one above). A frame takes 512 new
 * samples (every 13.1 ms), keeps the latest 512 of each octave, and returns 60 display bytes (the same scale as the STFT).
 * The kernel products are dmac against packed Q15 pairs: Re = X.(kr,ki), Im = X.(-ki,kr), one dmac each per coefficient;
 * the plain build has the same sums in C. The decimator is an 11-tap Q15 FIR (9 non-zero taps).
 * fpga/audio/model/cqt_model.py is the bit-exact model.
 */
#ifndef CQT_H
#define CQT_H
#include "stft_kernel.h"
#include "cqt_tables.h"

static int16_t cq_buf[CQ_NOCT][N] __attribute__((aligned(1024)));      /* octave 0 (top) .. 4; the latest 512 samples */
static int16_t cq_hist[CQ_NOCT][CQ_NTAPS - 1];                           /* the decimator's input history for octave o+1 */
static int16_t cq_s[N + CQ_NTAPS];                                       /* history + the stream being decimated */
static int16_t cq_x[N] __attribute__((aligned(1024)));
static uint32_t cq_y[N] __attribute__((aligned(2048)));

static inline int32_t acc_rdh16(void) { int32_t r; __asm__ volatile (".insn r CUSTOM_0, 2, 0, %0, x0, x16" : "=r" (r)); return r; }

/* decimate by 2: s holds 10 history samples then n new ones; writes n/2 outputs */
__attribute__((noipa)) void cq_decimate_plain(int16_t *out, const int16_t *s, int n)
{
  for (int j = 0; j < n / 2; j++) {
    const int16_t *p = s + 2 * j;
    int32_t a = 0;
    for (int k = 0; k < CQ_NTAPS; k++) a += (int32_t)cq_h[k] * p[k];
    out[j] = (int16_t)sat16_((a + 0x4000) >> 15);
  }
}
__attribute__((noipa)) void cq_decimate_dsp(int16_t *out, const int16_t *s, int n)
{
  for (int j = 0; j < n / 2; j++) {
    const int16_t *p = s + 2 * j;
    acc_set(0);
    mac(p[1], cq_h[1]); mac(p[2], cq_h[2]); mac(p[3], cq_h[3]); mac(p[4], cq_h[4]); mac(p[5], cq_h[5]);
    mac(p[6], cq_h[6]); mac(p[7], cq_h[7]); mac(p[8], cq_h[8]); mac(p[9], cq_h[9]);
    out[j] = (int16_t)acc_rdh15();
  }
}

/* the FFT input: the buffer, bit-reversed, imaginary part zero (no window: the kernel carries it) */
__attribute__((noipa)) void cq_copy_plain(uint32_t *y, const int16_t *x)
{
  for (int i = 0; i < N; i++) y[i] = (uint32_t)(uint16_t)x[stft_brev[i]];
}
__attribute__((noipa)) void cq_copy_dsp(uint32_t *y, const int16_t *x)
{
  AR_SET(0, x);  AR_CFG(0, N / 2 * 2);  AR_MODE(0, 1);
  for (int i = 0; i < N; i++) { int32_t a; LH_A(a, 0); y[i] = (uint32_t)a & 0xFFFF; }
  AR_MODE(0, 0);
}

/* the 12 coefficients of one octave from its spectrum y (bit-reversed order undone by the FFT): magnitudes into mag[12] */
__attribute__((noipa)) void cq_kernel_plain(const uint32_t *y, int32_t *re, int32_t *im)
{
  for (int k = 0; k < CQ_B; k++) {
    int32_t ar = 0, ai = 0;
    for (int e = cq_start[k]; e < cq_start[k + 1]; e++) {
      uint32_t w = y[cq_j[e]];
      int32_t xr = (int16_t)w, xi = (int16_t)(w >> 16);
      uint32_t ka = cq_ka[e];
      int32_t kr = (int16_t)ka, ki = (int16_t)(ka >> 16);
      ar += xr * kr + xi * ki;
      ai += xi * kr - xr * ki;
    }
    re[k] = sat16_((ar + 0x8000) >> 16);
    im[k] = sat16_((ai + 0x8000) >> 16);
  }
}
__attribute__((noipa)) void cq_kernel_dsp(const uint32_t *y, int32_t *re, int32_t *im)
{
  for (int k = 0; k < CQ_B; k++) {
    acc_set(0);
    for (int e = cq_start[k]; e < cq_start[k + 1]; e++) dmac(y[cq_j[e]], cq_ka[e]);
    re[k] = acc_rdh16();
    acc_set(0);
    for (int e = cq_start[k]; e < cq_start[k + 1]; e++) dmac(y[cq_j[e]], cq_kb[e]);
    im[k] = acc_rdh16();
  }
}

typedef struct { int peak_bin, peak_hz, peak_level; uint32_t ph[4]; } cqt_res_t;

/* One CQT frame: x = 512 new samples (after the gain). d60: the display bytes, bin 0 = 110 Hz. */
__attribute__((noipa)) void cqt_frame(const int16_t *x, int dsp, uint8_t *d60, cqt_res_t *res)
{
  uint32_t t0 = rd_cycle_k();
  /* the octave buffers: octave 0 takes the new samples; each next octave takes the decimated stream */
  const int16_t *stream = x;
  int n = N;
  for (int o = 0; o < CQ_NOCT; o++) {
    int16_t *b = cq_buf[o];
    for (int i = 0; i < N - n; i++) b[i] = b[i + n];
    for (int i = 0; i < n; i++) b[N - n + i] = stream[i];
    if (o < CQ_NOCT - 1) {
      for (int i = 0; i < CQ_NTAPS - 1; i++) cq_s[i] = cq_hist[o][i];
      for (int i = 0; i < n; i++) cq_s[CQ_NTAPS - 1 + i] = stream[i];
      for (int i = 0; i < CQ_NTAPS - 1; i++) cq_hist[o][i] = cq_s[n + i];
      static int16_t dec[N / 2];
      if (dsp) cq_decimate_dsp(dec, cq_s, n); else cq_decimate_plain(dec, cq_s, n);
      stream = dec;
      n >>= 1;
    }
  }
  uint32_t t1 = rd_cycle_k();
  uint32_t mags[CQ_NBINS];
  int L[CQ_NBINS];
  uint32_t t_fft = 0, t_ker = 0;
  for (int o = 0; o < CQ_NOCT; o++) {
    uint32_t a = rd_cycle_k();
    if (dsp) { cq_copy_dsp(cq_y, cq_buf[o]); fft_dsp(cq_y, N); } else { cq_copy_plain(cq_y, cq_buf[o]); fft_plain(cq_y, N); }
    uint32_t b = rd_cycle_k();
    int32_t re[CQ_B], im[CQ_B];
    if (dsp) cq_kernel_dsp(cq_y, re, im); else cq_kernel_plain(cq_y, re, im);
    uint32_t c = rd_cycle_k();
    t_fft += b - a; t_ker += c - b;
    for (int k = 0; k < CQ_B; k++) {
      int bin = (CQ_NOCT - 1 - o) * CQ_B + k;
      mags[bin] = mag_(re[k], im[k]);
      L[bin] = level_(mags[bin]);
      int v = ((L[bin] - 16) * 85) >> 6;
      d60[bin] = v < 0 ? 0 : v > 255 ? 255 : v;
    }
  }
  int k = 0;
  for (int i = 1; i < CQ_NBINS; i++) if (mags[i] > mags[k]) k = i;
  int a = k > 0 ? L[k - 1] : L[k], b = L[k], c = (k + 1 < CQ_NBINS) ? L[k + 1] : L[k];
  int den = a - 2 * b + c;
  int dl = den == 0 ? 0 : tdiv_(128 * (a - c), den);
  if (dl > 128) dl = 128;
  if (dl < -128) dl = -128;
  int hz = cq_hz[k];
  if (dl != 0) {
    int nb = dl > 0 ? k + 1 : k - 1;
    if (nb < 0) nb = 0;
    if (nb > CQ_NBINS) nb = CQ_NBINS;
    int ad = dl < 0 ? -dl : dl;
    hz += ((ad * ((int)cq_hz[nb] - (int)cq_hz[k])) / 128);
  }
  res->peak_bin = k; res->peak_hz = hz; res->peak_level = L[k];
  res->ph[0] = t1 - t0; res->ph[1] = t_fft; res->ph[2] = t_ker; res->ph[3] = rd_cycle_k() - t1 - t_fft - t_ker;
}

/* 60 CQT bytes -> 120 display entries: bin b at entry 2b, the entry after it the mean with the next bin */
static void cq_expand(uint8_t *d120, const uint8_t *d60)
{
  for (int b = 0; b < CQ_NBINS; b++) {
    d120[2 * b] = d60[b];
    d120[2 * b + 1] = (b + 1 < CQ_NBINS) ? (uint8_t)((d60[b] + d60[b + 1] + 1) >> 1) : d60[b];
  }
  for (int i = 2 * CQ_NBINS; i < 128; i++) d120[i] = 0;
}
#endif
