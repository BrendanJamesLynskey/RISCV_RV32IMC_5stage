/*
 * stft.c — the real-time STFT demo on the Nexys A7 (doc/stft_demo.md).
 *
 * The hardware (rtl/board/stft_*.v) turns the PDM microphone, or an on-chip test tone, into 16-bit samples at 39.0625 kHz in
 * a ring buffer. This program, every 128 new samples (3.28 ms): reads them, runs a 512-point Hann-windowed FFT
 * (stft_kernel.h: plain RV32IMC or Xbrvdsp, chosen by a switch while it runs), turns the first 128 bins into level bytes
 * (0..255, 0.375 dB per 1/16 octave scaled to 0..255), and commits them as one more column of the waterfall. It also writes
 * the text on the screen and fills the header of the USB stream frame.
 *
 * Switches (SW14 and SW15 are not used: SW15 is the display banner, SW14 belongs to the board-soak loader):
 *   SW0   build: 0 plain RV32IMC, 1 Xbrvdsp          SW1   source: 0 microphone, 1 on-chip tone
 *   SW2   tone: 0 fixed, 1 chirp (200 Hz up to 8 kHz, repeating)
 *   SW5:3 fixed tone: 250 500 1000 2000 3000 4000 6000 8000 Hz
 *   SW8:6 input gain: shift left by 0..7 (x1 .. x128) before the FFT
 *   SW9   view: 0 STFT (512-point FFT, linear frequency)   1 CQT (12 bins per octave, A2 to G#7, note names)
 *   SW13  video-path check: eight colour bars instead of the picture (the stream and the readouts go on)
 *   SW10  echo the input to the audio jack (the capped PWM)     SW11  a click marker to the audio jack instead
 */
#include <stdint.h>
#include "stft_kernel.h"
#include "cqt.h"

#define REG(a)   (*(volatile uint32_t *)(a))
#define GPIO_OUT REG(0x20000000u)
#define GPIO_IN  REG(0x20000004u)
#define GPIO_DIR REG(0x20000008u)
/* the running-demo code on the 7-segment display: two ASCII characters, see doc/board_bringup.md */
#define DEMO_CODE(a, b) (*(volatile uint32_t *)0x20000410u = ((uint32_t)(a) << 8) | (uint32_t)(b))
#define A_CTRL   REG(0x20000500u)
#define A_TONE   REG(0x20000504u)
#define A_FTW    REG(0x20000508u)
#define A_GAIN   REG(0x2000050Cu)
#define A_THR    REG(0x20000510u)
#define R_PTR    REG(0x20000600u)
#define R_DATA   REG(0x20000604u)
#define R_COUNT  REG(0x20000608u)
#define R_CLIP   REG(0x2000060Cu)
#define D_FB(i)  REG(0x20000700u + 4u * (i))
#define D_CTRL   REG(0x20000780u)
#define D_H0     REG(0x20000784u)
#define D_H1     REG(0x20000788u)
#define D_H2     REG(0x2000078Cu)
#define D_TADDR  REG(0x20000794u)
#define D_TDATA  REG(0x20000798u)

#define HOP_CYCLES (STFT_HOP * 1280u)       /* 128 samples at 39.0625 kHz, 50 MHz core clock */
#define CLK_HZ     50000000u

static const uint32_t tone_ftw[8] = { 429497u, 858993u, 1717987u, 3435974u, 5153961u, 6871948u, 10307922u, 13743895u };
static const uint16_t tone_hz[8]  = { 250, 500, 1000, 2000, 3000, 4000, 6000, 8000 };
#define CHIRP_LO 343597u                    /* 200 Hz */
#define CHIRP_HI 13743895u                  /* 8 kHz */

/* ---- text: an 80 x 22 character shadow, copied to the text RAM (uppercase only: the font has 32..95) ---- */
static char tb[22 * 80] __attribute__((aligned(4)));
static void put_str(int row, int col, const char *s) { while (*s && col < 80) tb[row * 80 + col++] = *s++; }
static void put_num(int row, int col, uint32_t v, int width)       /* right-justified, blank padded */
{
  for (int i = width - 1; i >= 0; i--) {
    tb[row * 80 + col + i] = (v == 0 && i < width - 1) ? ' ' : (char)('0' + v % 10);
    v /= 10;
  }
}
static void flush_rows(int r0, int r1)
{
  D_TADDR = (uint32_t)(r0 * 20);
  const uint32_t *w = (const uint32_t *)(tb + r0 * 80);
  for (int i = 0; i < (r1 - r0) * 20; i++) D_TDATA = w[i];
}
static void clear_text(void) { for (int i = 0; i < 22 * 80; i++) tb[i] = ' '; }

static void draw_axes(int view)
{
  for (int i = 3 * 80; i < 22 * 80; i++) tb[i] = ' ';
  for (int i = 0; i < 80; i++) tb[i] = ' ';
  if (!view) {
    static const struct { int y; const char *s; } lab[] = { {606, "0 KHZ"}, {501, "2 KHZ"}, {396, "4 KHZ"}, {291, "6 KHZ"}, {187, "8 KHZ"} };
    put_str(0, 1, "BRV32P  REAL-TIME STFT  512-PT HANN  HOP 128  39.06 KS/S  76.3 HZ PER BIN");
    for (int i = 0; i < 5; i++) put_str(lab[i].y / 32, 2, lab[i].s);
    put_str(19, 6, "-1.7 S");  put_str(19, 36, "TIME");  put_str(19, 68, "NOW");
  } else {
    static const struct { int y; const char *s; } lab[] = { {606, "A2 110"}, {510, "A3 220"}, {414, "A4 440"}, {318, "A5 880"}, {222, "A6 1760"}, {126, "A7 3520"} };
    put_str(0, 1, "BRV32P  REAL-TIME CQT  12 BINS PER OCTAVE  A2 TO G#7  BROWN-PUCKETTE ON A 512-PT FFT  HOP 512");
    for (int i = 0; i < 6; i++) put_str(lab[i].y / 32, 0, lab[i].s);
    put_str(19, 6, "-6.7 S");  put_str(19, 36, "TIME");  put_str(19, 68, "NOW");
  }
  put_str(3, 75, "LOUD");   put_str(18, 75, "QUIET");   /* right of the colour bar (x 1176..1199): column 75 starts at x 1200 */
}

/* ---- the sample buffer: 1024 samples, the window slides by 128 each frame; moved back every fourth frame ---- */
static int16_t sbuf[1024] __attribute__((aligned(4)));
static uint8_t dd[STFT_NBINS] __attribute__((aligned(4)));

static void read_pairs(int16_t *dst, uint32_t first_pair, int n)
{
  R_PTR = first_pair & 511u;
  uint32_t *d = (uint32_t *)dst;
  for (int i = 0; i < n; i++) d[i] = R_DATA;
}

int main(void)
{
  DEMO_CODE('S', 't');
  GPIO_DIR = 0xFFFFFFFFu;
  clear_text();
  draw_axes(0);
  put_str(4, 20, "WAITING FOR THE MICROPHONE");
  flush_rows(0, 22);
  A_GAIN = 64;
  A_CTRL = 1;                                   /* microphone on, amplifier off */
  uint32_t last_sw = 0xFFFFFFFFu;

  uint32_t base = 0, rp = 0, frames = 0, dropped = 0, drop_flag = 0, clip_total = 0, seq = 0;
  uint32_t ftw_chirp = CHIRP_LO;
  uint32_t acc_work = 0, acc_lat = 0, t_fps0 = 0, fps = 0, load_pct = 0, lat_us100 = 0, cyc_frame = 0;
  int started = 0, cur_view = 0, ever = 0;
  stft_peak_t pk;
  cqt_res_t cr;
  uint32_t ph[4];
  static uint8_t d60[CQ_NBINS];

  for (;;) {
    uint32_t sw = GPIO_IN & 0x3FFFu;            /* SW13..0: SW14 and SW15 are not ours */
    int dsp = sw & 1, tone = (sw >> 1) & 1, chirp = (sw >> 2) & 1, fsel = (sw >> 3) & 7;
    int gsh = (sw >> 6) & 7, view = (sw >> 9) & 1, echo = (sw >> 10) & 1, marker = (sw >> 11) & 1, testpat = (sw >> 13) & 1;
    if (sw != last_sw) {
      last_sw = sw;
      A_TONE = (uint32_t)tone | ((uint32_t)echo << 4) | ((uint32_t)marker << 5);
      A_CTRL = 1u | ((echo || marker) ? 2u : 0u);
      if (!chirp) A_FTW = tone_ftw[fsel];
    }
    if (view != cur_view) {                      /* the other view: new axes, start the window again */
      cur_view = view; started = 0;
      draw_axes(view);
      flush_rows(0, 22);
      for (int i = 0; i < 512; i++) sbuf[i] = 0;
      for (int i = 0; i < CQ_NOCT * N; i++) ((int16_t *)cq_buf)[i] = 0;
      for (int i = 0; i < CQ_NOCT * (CQ_NTAPS - 1); i++) ((int16_t *)cq_hist)[i] = 0;
    }

    uint32_t pairs = R_COUNT;
    uint32_t hop_pairs = view ? 256u : 64u;      /* new samples per frame, in pairs: 512 (CQT) or 128 (STFT) */
    if (!started) {                              /* first window: the newest 256 pairs */
      if (pairs < 256) continue;
      rp = pairs - 256;
      if (!view) read_pairs(sbuf, rp, 256);
      rp += 256; base = 0; started = 1; t_fps0 = rd_cycle_k(); acc_work = 0; acc_lat = 0; frames &= ~31u;
      if (!ever) { for (int i = 0; i < 80; i++) tb[4 * 80 + i] = ' '; flush_rows(4, 5); ever = 1; }
      if (!view) continue;
      rp -= 256;                                 /* the CQT's first frame uses those 512 samples */
    }
    uint32_t lag = pairs - rp;
    if (lag < hop_pairs) continue;               /* wait for the next hop's samples */
    uint32_t t0 = rd_cycle_k();
    uint32_t late = (lag - hop_pairs) * 2560u;   /* cycles since the frame's newest sample arrived (to 2 samples) */
    uint32_t hz, level_pk, nbins, pkbin;
    uint8_t *dsend = dd;
    if (view) {
      if (lag > 400) { dropped += (lag - hop_pairs) / hop_pairs; drop_flag = 1; rp = pairs - 256; late = 0; }
      read_pairs(sbuf, rp, 256);
      rp += 256;
      stft_gain(stft_x, sbuf, gsh);
      cqt_frame(stft_x, dsp, d60, &cr);
      cq_expand(dd, d60);
      hz = (uint32_t)cr.peak_hz; level_pk = (uint32_t)cr.peak_level; nbins = 120; pkbin = 2u * (uint32_t)cr.peak_bin;
    } else {
      uint32_t nb;
      if (lag > 400) {                           /* the ring (512 pairs) is about to overwrite: resync, count the loss */
        dropped += (lag - 64) / 64; drop_flag = 1;
        rp = pairs - 256;
        read_pairs(sbuf, rp, 256);
        rp += 256; nb = 0; late = 0;
      } else {
        nb = base + 128;                         /* the window slides by 128 samples; the buffer holds 1024 */
        if (nb > 512) {                          /* move the last 384 samples (192 words) back to the start */
          uint32_t *w = (uint32_t *)sbuf;
          for (int i = 0; i < 192; i++) w[i] = w[i + 320];
          nb = 0;
        }
        read_pairs(sbuf + nb + 384, rp, 64);
        rp += 64;
      }
      int16_t *win = sbuf + nb;
      base = nb;
      if (tone && chirp) {                       /* a chirp: the frequency word grows by 1/512 per frame, then wraps */
        A_FTW = ftw_chirp;
        ftw_chirp += ftw_chirp >> 9;
        if (ftw_chirp > CHIRP_HI) ftw_chirp = CHIRP_LO;
      }
      stft_frame(win, gsh, dsp, dd, &pk, ph);
      hz = (uint32_t)pk.peak_hz; level_pk = (uint32_t)pk.peak_level; nbins = 128; pkbin = (uint32_t)pk.peak_bin;
    }
    if (view && tone && chirp) {                 /* the chirp in the CQT view: the same growth per frame, four times as fast */
      A_FTW = ftw_chirp;
      ftw_chirp += ftw_chirp >> 7;
      if (ftw_chirp > CHIRP_HI) ftw_chirp = CHIRP_LO;
    }

    const uint32_t *p = (const uint32_t *)dsend;
    for (int i = 0; i < 32; i++) D_FB(i) = p[i];
    uint32_t clip = R_CLIP; R_CLIP = 0; clip_total += clip;
    cyc_frame = rd_cycle_k() - t0;
    acc_work += cyc_frame; acc_lat += cyc_frame + late;
    uint32_t flags = (uint32_t)dsp | ((uint32_t)view << 1) | ((uint32_t)tone << 2) | ((uint32_t)chirp << 3) |
                     ((uint32_t)echo << 4) | ((uint32_t)drop_flag << 5) | ((uint32_t)marker << 6) | ((uint32_t)testpat << 7);
    D_H0 = (hz << 16) | (flags << 8) | (seq & 0xFFu);
    D_H1 = (load_pct << 24) | (cyc_frame & 0xFFFFFFu);
    D_H2 = (pkbin << 24) | (nbins << 16) | (clip_total > 0xFFFFu ? 0xFFFFu : clip_total);
    D_CTRL = 3;                                  /* commit the column and stream it */
    seq++; frames++; drop_flag = 0;

    if ((frames & 31u) == 0) {                   /* once in 32 frames: the readouts */
      uint32_t t = rd_cycle_k();
      uint32_t dt = t - t_fps0; t_fps0 = t;
      fps = dt ? 1600000000u / dt : 0;           /* 32 frames x 50e6 / dt */
      load_pct = (acc_work / 32u) * 100u / (hop_pairs * 2u * 1280u);
      lat_us100 = (acc_lat / 32u) / 5000u;       /* 0.1 ms units */
      acc_work = 0; acc_lat = 0;
      for (int i = 80; i < 240; i++) tb[i] = ' ';
      put_str(1, 1, "PEAK");  put_num(1, 6, hz, 5);  put_str(1, 12, "HZ");
      if (view) { static const char *nn[12] = {"A", "A#", "B", "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#"};
                  uint32_t b = (uint32_t)cr.peak_bin; put_str(1, 16, nn[b % 12]); put_num(1, 19, 2u + (b + 9u) / 12u, 1); }
      else { put_str(1, 16, "BIN");  put_num(1, 20, pkbin, 3); }
      put_str(1, 25, "LEVEL");  put_num(1, 31, level_pk, 3);
      put_str(1, 37, "BUILD");  put_str(1, 43, dsp ? "XBRVDSP" : "PLAIN");
      put_str(1, 53, tone ? (chirp ? "SOURCE CHIRP" : "SOURCE TONE") : "SOURCE MIC");
      put_str(2, 1, "CYCLES/FRAME");  put_num(2, 14, cyc_frame, 7);  put_str(2, 23, "CPU");  put_num(2, 27, load_pct, 3);
      put_str(2, 30, "%");  put_str(2, 33, "FPS");  put_num(2, 37, fps, 4);
      put_str(2, 43, "LATENCY");  put_num(2, 51, lat_us100 / 10, 3);  put_str(2, 54, ".");  put_num(2, 55, lat_us100 % 10, 1);
      put_str(2, 57, "MS");  put_str(2, 61, "DROPPED");  put_num(2, 69, dropped > 99 ? 99 : dropped, 2);
      put_str(2, 72, "CLIP");  put_num(2, 77, clip_total > 999 ? 999 : clip_total, 3);
      flush_rows(1, 3);
      GPIO_OUT = ((hz / 1000u) << 28) | (((hz / 100u) % 10u) << 24) | (((hz / 10u) % 10u) << 20) | ((hz % 10u) << 16) |
                 (level_pk >= 208 ? 0xFFFFu : (0xFFFFu >> (16 - level_pk / 13u)));
    }
  }
}
