/*
 * menu.c — the benchmark menu: runs FIR, FFT, AES and polynomial multiplication in turn, each for DWELL core
 * cycles, and tells the dashboard (hardware) the program name. The dashboard draws the CPI stack from the
 * core's own counters, so the picture changes shape from one benchmark to the next. Button C (GPIO bit 16)
 * holds the current benchmark; the 7-segment display shows the benchmark number and the loop count.
 *
 *   FIR      32-tap, 16-bit: multiply-accumulate, loads, regular loops
 *   FFT      64-point radix-2, Q15: multiplies, strided loads, bit reversal
 *   AES      AES-128 encrypt in software, S-box computed at start: table loads, shifts
 *   POLYMUL  64-coefficient negacyclic product mod 3329: multiplies, remainders (the divider)
 */
#include <stdint.h>
#ifndef DWELL
#define DWELL 120000000u          /* 2.4 s per benchmark at 50 MHz */
#endif

#define GPIO_OUT  (*(volatile uint32_t *)0x20000000u)
#define GPIO_IN   (*(volatile uint32_t *)0x20000004u)
#define GPIO_DIR  (*(volatile uint32_t *)0x20000008u)
/* the running-demo code on the 7-segment display: two ASCII characters, see doc/board_bringup.md */
#define DEMO_CODE(a, b) (*(volatile uint32_t *)0x20000410u = ((uint32_t)(a) << 8) | (uint32_t)(b))
#define DASH(i)   (*(volatile uint32_t *)(0x20000400u + 4u * (i)))

static inline uint32_t rd_cycle(void) { uint32_t v; __asm__ volatile ("csrr %0, mcycle" : "=r"(v)); return v; }

static void set_name(const char *s) {            /* 16 characters, space padded, as four little-endian words */
  uint32_t w[4] = {0x20202020u, 0x20202020u, 0x20202020u, 0x20202020u};
  for (int i = 0; i < 16 && s[i]; i++)
    w[i >> 2] = (w[i >> 2] & ~(0xFFu << (8 * (i & 3)))) | ((uint32_t)(uint8_t)s[i] << (8 * (i & 3)));
  for (int i = 0; i < 4; i++) DASH(i) = w[i];
}

/* ---- FIR ---- */
static int16_t fx[160], fh[32];
static int32_t k_fir(void) {
  int32_t acc = 0;
  for (int n = 0; n < 128; n++) {
    int32_t s = 0;
    for (int k = 0; k < 32; k++) s += (int32_t)fh[k] * fx[n + 31 - k];
    acc += s >> 8;
  }
  return acc;
}

/* ---- FFT, 64 points, Q15 ---- */
static const int16_t TW[32][2] = {
  {32767, 0}, {32609, -3212}, {32137, -6393}, {31356, -9512}, {30273, -12540}, {28898, -15447}, {27245, -18205}, {25329, -20788},
  {23170, -23170}, {20788, -25329}, {18205, -27245}, {15447, -28898}, {12540, -30273}, {9512, -31356}, {6393, -32137}, {3212, -32609},
  {0, -32767}, {-3212, -32609}, {-6393, -32137}, {-9512, -31356}, {-12540, -30273}, {-15447, -28898}, {-18205, -27245}, {-20788, -25329},
  {-23170, -23170}, {-25329, -20788}, {-27245, -18205}, {-28898, -15447}, {-30273, -12540}, {-31356, -9512}, {-32137, -6393}, {-32609, -3212},
};
static int32_t re[64], im[64];
static int32_t k_fft(void) {
  for (int i = 0; i < 64; i++) { re[i] = ((i * 37) & 0xFF) - 128; im[i] = 0; }
  for (int i = 1, j = 0; i < 64; i++) {                       /* bit reversal */
    int bit = 32;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) { int32_t t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
  }
  for (int len = 2; len <= 64; len <<= 1) {
    int step = 64 / len;
    for (int i = 0; i < 64; i += len)
      for (int k = 0; k < len / 2; k++) {
        int32_t wr = TW[k * step][0], wi = TW[k * step][1];
        int a = i + k, b = i + k + len / 2;
        int32_t tr = (re[b] * wr - im[b] * wi) >> 15, ti = (re[b] * wi + im[b] * wr) >> 15;
        re[b] = re[a] - tr; im[b] = im[a] - ti; re[a] += tr; im[a] += ti;
      }
  }
  return re[1] + im[3];
}

/* ---- AES-128 ---- */
static uint8_t sbox[256];
static uint8_t xt(uint8_t x) { return (uint8_t)((x << 1) ^ ((x >> 7) * 0x1b)); }
static void aes_init(void) {
  uint8_t p = 1, q = 1;
  do {                                                        /* the S-box from the field's inverse */
    p = p ^ (uint8_t)(p << 1) ^ (uint8_t)((p & 0x80) ? 0x1b : 0);
    q ^= q << 1; q ^= q << 2; q ^= q << 4; q ^= (q & 0x80) ? 0x09 : 0;
    uint8_t x = q ^ (uint8_t)((q << 1) | (q >> 7)) ^ (uint8_t)((q << 2) | (q >> 6)) ^ (uint8_t)((q << 3) | (q >> 5)) ^ (uint8_t)((q << 4) | (q >> 4));
    sbox[p] = x ^ 0x63;
  } while (p != 1);
  sbox[0] = 0x63;
}
static uint8_t rk[176], st[16];
static int32_t k_aes(void) {
  static const uint8_t key[16] = {0x2b,0x7e,0x15,0x16,0x28,0xae,0xd2,0xa6,0xab,0xf7,0x15,0x88,0x09,0xcf,0x4f,0x3c};
  for (int i = 0; i < 16; i++) { rk[i] = key[i]; st[i] = (uint8_t)(i * 17); }
  uint8_t rc = 1;
  for (int i = 16; i < 176; i += 4) {
    uint8_t t[4] = {rk[i-4], rk[i-3], rk[i-2], rk[i-1]};
    if ((i & 15) == 0) { uint8_t u = t[0]; t[0] = sbox[t[1]] ^ rc; t[1] = sbox[t[2]]; t[2] = sbox[t[3]]; t[3] = sbox[u]; rc = xt(rc); }
    for (int j = 0; j < 4; j++) rk[i + j] = rk[i - 16 + j] ^ t[j];
  }
  for (int r = 0; r <= 10; r++) {
    for (int i = 0; i < 16; i++) st[i] ^= rk[16 * r + i];
    if (r == 10) break;
    uint8_t t[16];
    for (int i = 0; i < 16; i++) t[i] = sbox[st[(i + 4 * (i & 3)) & 15]];   /* SubBytes + ShiftRows */
    if (r < 9) for (int c = 0; c < 4; c++) {
      uint8_t a0 = t[4*c], a1 = t[4*c+1], a2 = t[4*c+2], a3 = t[4*c+3], x = a0 ^ a1 ^ a2 ^ a3;
      st[4*c] = a0 ^ x ^ xt(a0 ^ a1); st[4*c+1] = a1 ^ x ^ xt(a1 ^ a2); st[4*c+2] = a2 ^ x ^ xt(a2 ^ a3); st[4*c+3] = a3 ^ x ^ xt(a3 ^ a0);
    } else for (int i = 0; i < 16; i++) st[i] = t[i];
  }
  return st[0] | (st[1] << 8);
}

/* ---- polynomial multiplication, 64 coefficients, mod x^64 + 1 and mod 3329 ---- */
static int32_t pa[64], pb[64], pc[64];
static int32_t k_poly(void) {
  for (int i = 0; i < 64; i++) { pa[i] = (i * 53 + 7) % 3329; pb[i] = (i * 91 + 11) % 3329; pc[i] = 0; }
  for (int i = 0; i < 64; i++)
    for (int j = 0; j < 64; j++) {
      int32_t v = pa[i] * pb[j];
      int k = i + j;
      if (k >= 64) { k -= 64; v = -v; }
      pc[k] = (pc[k] + v) % 3329;
    }
  return pc[0] + pc[63];
}

int main(void) {
  DEMO_CODE('d', '1');
  GPIO_DIR = 0xFFFFFFFFu;
  for (int i = 0; i < 160; i++) fx[i] = (int16_t)((i * 37) & 0x3FF) - 512;
  for (int i = 0; i < 32; i++) fh[i] = (int16_t)(i * 11 - 160);
  aes_init();
  static const char *const name[4] = { "FIR 32 TAP", "FFT 64 POINT", "AES 128", "POLYMUL 64" };
  static int32_t (*const kern[4])(void) = { k_fir, k_fft, k_aes, k_poly };
  uint32_t loops = 0, sink = 0;
  for (int b = 0;; b = (b + 1) & 3) {
    set_name(name[b]);
    uint32_t t0 = rd_cycle();
    while (rd_cycle() - t0 < DWELL || (GPIO_IN & 0x10000u)) {         /* button C holds the benchmark */
      sink += (uint32_t)kern[b]();
      loops++;
      GPIO_OUT = (((uint32_t)b + 1u) << 28) | ((loops & 0xFFFu) << 16) | (sink & 0xFFFFu);
    }
  }
}
