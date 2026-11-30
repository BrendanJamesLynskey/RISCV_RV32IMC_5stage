/*
 * stft_test.c — the STFT kernels on the core (tests/bench harness), against the integer model.
 * Each case (tones, two tones, a chirp, loud and quiet inputs with a gain) runs through the plain kernel and the
 * Xbrvdsp kernel; the display bytes and the peak must equal the model's, bit for bit. Marks (bench.h):
 *   20 and 25 around each frame; with -DSTFT_MARKS the kernel adds 10 start, 11 after gain, 12 after window+copy,
 *   13 after the FFT, 14 after the magnitudes.
 * Marks 30 and 35 wrap each CQT frame. main returns 0 on pass, else 2*case+build+1 of the first STFT failure
 * (build 0 plain, 1 Xbrvdsp), or 100 + 2*frame+build of the first CQT failure.
 */
#include <stdint.h>
#include "bench.h"
#include "stft_test_data.h"
#include "stft_kernel.h"
#include "cqt.h"

static uint8_t dd[STFT_NBINS];
static stft_peak_t pk;
static uint32_t ph[4];

int main(void)
{
  for (int b = 0; b < 2; b++)
    for (int c = 0; c < NCASES; c++) {
      for (int rep = 0; rep < (c == 0 ? 2 : 1); rep++) {     /* case 0 twice: cold, then warm caches */
        BENCH_MARK(20);
        stft_frame(case_x[c], case_gain[c], b, dd, &pk, ph);
        BENCH_MARK(25);
      }
      for (int i = 0; i < STFT_NBINS; i++) if (dd[i] != case_d[c][i]) return 2 * c + b + 1;
      if (pk.peak_bin != case_peak_bin[c] || pk.peak_hz != case_peak_hz[c]) return 2 * c + b + 1;
    }
  /* the constant-Q view: five frames of each input, each build from a cleared state */
  static uint8_t d60[60];
  static cqt_res_t cr;
  for (int b = 0; b < 2; b++)
    for (int c = 0; c < NCQCASES; c++) {
      for (int i = 0; i < CQ_NOCT * N; i++) ((int16_t *)cq_buf)[i] = 0;
      for (int i = 0; i < CQ_NOCT * (CQ_NTAPS - 1); i++) ((int16_t *)cq_hist)[i] = 0;
      for (int f = 0; f < NCQFRAMES; f++) {
        for (int i = 0; i < N; i++) cq_x[i] = cq_x_in[c][f * N + i];
        BENCH_MARK(30);
        cqt_frame(cq_x, b, d60, &cr);
        BENCH_MARK(35);
        int e = c * NCQFRAMES + f;
        for (int i = 0; i < 60; i++) if (d60[i] != cq_exp_d[e][i]) return 100 + 2 * e + b;
        if (cr.peak_bin != cq_exp_bin[e] || cr.peak_hz != cq_exp_hz[e]) return 100 + 2 * e + b;
      }
    }
  return 0;
}
