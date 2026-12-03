/*
 * dspcmp.h — the float32 kernels of the DSP comparison (dspcmp_float.c).
 */
#ifndef DSPCMP_H
#define DSPCMP_H

typedef struct { float re, im; } cf32;

void fir_f32(const float *x, const float *h, float *y, int outs, int taps);
float energy_f32(const float *x, int n);
void biquad_f32(float *y, const float *c, int n, int sections);
void fft_bitrev_f32(cf32 *y, const cf32 *x, int n);
void fft_stages_f32(cf32 *y, const cf32 *w, int n);

#endif
