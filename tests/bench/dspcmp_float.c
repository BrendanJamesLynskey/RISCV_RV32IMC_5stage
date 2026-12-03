/*
 * dspcmp_float.c — the DSP comparison's float32 kernels (doc/dsp_vs_standard.md).
 *
 * The same filters as dsp.c's fixed-point kernels, written as anyone would
 * write them in float: no scaling, rounding or saturation. Built twice:
 * -march=rv32imac (soft float: GCC calls libgcc's __addsf3, __mulsf3,
 * __subsf3; measured on the RTL) and -march=rv32imafc -mabi=ilp32f (hardware
 * float: run on Spike for the instruction counts of the estimate).
 * gen_dspcmp.py has the same algorithms in the same order.
 */
#include "dspcmp.h"

__attribute__((noipa))
void fir_f32(const float *x, const float *h, float *y, int outs, int taps)
{
  for (int n = 0; n < outs; n++) {
    float acc = 0.0f;
    for (int k = 0; k < taps; k++)
      acc += h[k] * x[n + k];
    y[n] = acc;
  }
}

__attribute__((noipa))
float energy_f32(const float *x, int n)
{
  float acc = 0.0f;
  for (int i = 0; i < n; i++)
    acc += x[i] * x[i];
  return acc;
}

/* Direct form I, c[5s..5s+4] = (b0, b1, b2, a1, a2), in place over y */
__attribute__((noipa))
void biquad_f32(float *y, const float *c, int n, int sections)
{
  for (int s = 0; s < sections; s++, c += 5) {
    float b0 = c[0], b1 = c[1], b2 = c[2], a1 = c[3], a2 = c[4];
    float x1 = 0.0f, x2 = 0.0f, y1 = 0.0f, y2 = 0.0f;
    for (int i = 0; i < n; i++) {
      float x0 = y[i];
      float acc = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1; x1 = x0; y2 = y1; y1 = acc;
      y[i] = acc;
    }
  }
}

/* Bit-reversed copy, the same Gold-Rader counter as fft_bitrev */
__attribute__((noipa))
void fft_bitrev_f32(cf32 *y, const cf32 *x, int n)
{
  int j = 0;
  for (int i = 0; i < n; i++) {
    y[i] = x[j];
    int k = n >> 1;
    while (j & k) {
      j ^= k;
      k >>= 1;
    }
    j |= k;
  }
}

/* Radix-2 butterflies; w[k] = exp(-2 pi i k / n), k < n/2; no scaling */
__attribute__((noipa))
void fft_stages_f32(cf32 *y, const cf32 *w, int n)
{
  for (int len = 2, step = n / 2; len <= n; len <<= 1, step >>= 1) {
    int half = len >> 1;
    for (int s = 0; s < n; s += len)
      for (int j = 0; j < half; j++) {
        cf32 t, a = y[s + j], b = y[s + j + half], wk = w[j * step];
        t.re = b.re * wk.re - b.im * wk.im;
        t.im = b.re * wk.im + b.im * wk.re;
        y[s + j].re = a.re + t.re;
        y[s + j].im = a.im + t.im;
        y[s + j + half].re = a.re - t.re;
        y[s + j + half].im = a.im - t.im;
      }
  }
}
