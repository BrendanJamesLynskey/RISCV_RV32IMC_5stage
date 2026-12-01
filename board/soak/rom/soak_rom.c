/*
 * soak_rom.c — the UART loader of the board soak (doc/board_soak.md). Boot ROM at 0x8000_0000, entered at reset.
 *
 * SW14 up: wait for programs over the UART. SW14 down: print a line and idle (the board is not soaking).
 * The framing is the one of fpga/kem (kem_board.c, host.py):
 *     0xC3 | type | len (u16 LE) | payload | CRC-16/CCITT-FALSE of type..payload (u16 LE)
 *
 *   0x00 PING                 -> 0x80 HELLO  {id 'S', version, rom_ok, sw14, sram bytes/1024 (u16)}
 *   0x10 LOAD  addr(4) data   -> 0x90 ACK    {addr(4), len(2)}      data is written to the SRAM at addr (0x8000_4000..0x8002_0000)
 *   0x11 RUN   entry, exc_handler, sig_addr, sig_words, irq_seed, irq_min, irq_mask, budget (8 x u32)
 *                             -> 0x91 RESULT (when the program returns, or the watchdog fires)
 *   0x12 PEEK  addr(4), words(2) -> 0x92 MEM {words}
 *   0x13 LED   gpio_out(4)    -> 0x90 ACK     (LEDs and the four display digits)
 *   0x14 BAUD  clk_div(2)     -> 0x90 ACK, then the UART switches to the new divisor
 *   anything else, bad CRC, bad length, address out of range -> 0xFF NAK {1 crc, 2 type, 3 length, 5 range}
 *
 * RUN: the ROM patches its exception dispatch to the program's handler, arms the timer, enables the timer interrupt
 * and jumps to entry (FENCE.I first). The program ends with `j ROM_DONE` (0x8000_0004) after storing its
 * signature (sig_words words at sig_addr). The timer interrupt fires at pseudo-random intervals (irq_seed != 0;
 * xorshift32, period = irq_min + (state & irq_mask) cycles); soak_irq counts it and re-arms it, and the assembly
 * entry saves and restores every register, so the program cannot tell. With irq_seed == 0 the timer fires once, at
 * the cycle budget: that is the watchdog, and the same handler answers it with a HANG result.
 *
 * RESULT payload: status u8 (0 done, 1 hang, 2 trap in the ROM), rom_ok u8, 2 pad, then u32 LE: cycles, instret,
 * interrupts, sig_hash, hang_pc (mepc at the watchdog; mcause for status 2), lfsr_final, sig_words, hpm[14]
 * (mhpmcounter3..16 deltas), then the signature words.
 */
#include <stdint.h>

#define GPIO_BASE   0x20000000u
/* the running-demo code on the 7-segment display: two ASCII characters, see doc/board_bringup.md */
#define DEMO_CODE(a, b) (*(volatile uint32_t *)0x20000410u = ((uint32_t)(a) << 8) | (uint32_t)(b))
#define UART_BASE   0x20000100u
#define TIMER_BASE  0x20000200u
#define GPIO_OUT    (*(volatile uint32_t *)(GPIO_BASE + 0x00))
#define GPIO_IN     (*(volatile uint32_t *)(GPIO_BASE + 0x04))
#define GPIO_DIR    (*(volatile uint32_t *)(GPIO_BASE + 0x08))
#define UART_TX     (*(volatile uint32_t *)(UART_BASE + 0x00))
#define UART_RX     (*(volatile uint32_t *)(UART_BASE + 0x04))
#define UART_STATUS (*(volatile uint32_t *)(UART_BASE + 0x08))
#define UART_DIV    (*(volatile uint32_t *)(UART_BASE + 0x0C))
#define TMR_CTRL    (*(volatile uint32_t *)(TIMER_BASE + 0x00))
#define TMR_PRE     (*(volatile uint32_t *)(TIMER_BASE + 0x04))
#define TMR_CMP     (*(volatile uint32_t *)(TIMER_BASE + 0x08))
#define TMR_COUNT   (*(volatile uint32_t *)(TIMER_BASE + 0x0C))
#define TMR_FLAG    (*(volatile uint32_t *)(TIMER_BASE + 0x10))

#define PROG_LO 0x80004000u
#define PROG_HI 0x80020000u
#define VERSION 1

/* State shared with the interrupt handler lives at the low alias 0x500 (see link_rom.ld): one name for each word. */
struct ctx {
  uint32_t intr;        /* 0x00 interrupts taken during this program */
  uint32_t lfsr;        /* 0x04 xorshift32 state */
  uint32_t irq_min;     /* 0x08 */
  uint32_t irq_mask;    /* 0x0C */
  uint32_t t_start;     /* 0x10 mcycle at launch */
  uint32_t budget;      /* 0x14 cycles before the watchdog answers */
  uint32_t irq_on;      /* 0x18 */
  uint32_t mepc;        /* 0x1C  saved by the assembly entry */
  uint32_t mcause;      /* 0x20 */
  uint32_t mtval;       /* 0x24 */
  uint32_t hang_pc;     /* 0x28 */
};
#define C ((volatile struct ctx *)0x500)

#define SYNC 0xC3
#define T_PING 0x00
#define T_LOAD 0x10
#define T_RUN  0x11
#define T_PEEK 0x12
#define T_LED  0x13
#define T_BAUD 0x14
#define R_HELLO 0x80
#define R_ACK 0x90
#define R_RESULT 0x91
#define R_MEM 0x92
#define R_NAK 0xFF
#define E_CRC 1
#define E_TYPE 2
#define E_LEN 3
#define E_RANGE 5

extern char __rom_text_start[], __rom_text_end[];
void launch(uint32_t entry);
void patch_exc(uint32_t insn);
void loader_loop(void) __attribute__((noreturn));

static uint8_t  rxbuf[1100];
static uint32_t rom_hash0, rom_ok, nprog;
static uint32_t hpm0[14], cyc0, ins0;
static uint32_t run_sig_addr, run_sig_words;
static uint8_t  txbuf[88 + 4 * 512];

static inline uint32_t rd_mcycle(void)   { uint32_t v; __asm__ volatile ("csrr %0, mcycle" : "=r"(v)); return v; }
static inline uint32_t rd_minstret(void) { uint32_t v; __asm__ volatile ("csrr %0, minstret" : "=r"(v)); return v; }
#define HPM(n) ({ uint32_t v_; __asm__ volatile ("csrr %0, " #n : "=r"(v_)); v_; })
static void hpm_read(uint32_t *o)
{
  o[0] = HPM(0xB03); o[1] = HPM(0xB04); o[2] = HPM(0xB05); o[3] = HPM(0xB06); o[4] = HPM(0xB07); o[5] = HPM(0xB08);
  o[6] = HPM(0xB09); o[7] = HPM(0xB0A); o[8] = HPM(0xB0B); o[9] = HPM(0xB0C); o[10] = HPM(0xB0D); o[11] = HPM(0xB0E);
  o[12] = HPM(0xB0F); o[13] = HPM(0xB10);
}

/* ---- the hash both sides compute over the signature words (host: gen_soak.sig_hash) ---- */
static uint32_t sig_hash(const volatile uint32_t *w, uint32_t n)
{
  uint32_t h = 0x811C9DC5u;
  for (uint32_t i = 0; i < n; i++) { h = (h ^ w[i]) * 0x01000193u; h ^= h >> 15; }
  return h;
}

/* ---- UART and framing ---- */
static uint8_t get_byte(void) { while (!(UART_STATUS & 2)) ; return (uint8_t)UART_RX; }
static void put_byte(uint8_t c) { while (UART_STATUS & 1) ; UART_TX = c; }
static void puts_(const char *s) { while (*s) put_byte((uint8_t)*s++); }

static const uint16_t crc_tab[16] = {
  0x0000, 0x1021, 0x2042, 0x3063, 0x4084, 0x50A5, 0x60C6, 0x70E7,
  0x8108, 0x9129, 0xA14A, 0xB16B, 0xC18C, 0xD1AD, 0xE1CE, 0xF1EF };
static uint16_t crc_add(uint16_t crc, uint8_t b)
{
  crc = (uint16_t)((crc << 4) ^ crc_tab[((crc >> 12) ^ (b >> 4)) & 15]);
  crc = (uint16_t)((crc << 4) ^ crc_tab[((crc >> 12) ^ b) & 15]);
  return crc;
}
static void send(uint8_t type, const uint8_t *p, unsigned n)
{
  uint16_t crc = 0xFFFF;
  uint8_t hdr[3] = { type, (uint8_t)n, (uint8_t)(n >> 8) };
  put_byte(SYNC);
  for (int i = 0; i < 3; i++) { crc = crc_add(crc, hdr[i]); put_byte(hdr[i]); }
  for (unsigned i = 0; i < n; i++) { crc = crc_add(crc, p[i]); put_byte(p[i]); }
  put_byte((uint8_t)crc);
  put_byte((uint8_t)(crc >> 8));
}
static void nak(uint8_t why) { send(R_NAK, &why, 1); }
static void put_u32(uint8_t *p, uint32_t v) { for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i)); }
static uint32_t get_u32(const uint8_t *p) { return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }

/* One frame: the type, -1 (CRC wrong, frame consumed) or -2 (length too large, payload not read: the host lets the line go quiet). */
static int recv(unsigned *len)
{
  uint16_t crc = 0xFFFF;
  while (get_byte() != SYNC) ;
  uint8_t type = get_byte(), lo = get_byte(), hi = get_byte();
  unsigned n = lo | ((unsigned)hi << 8);
  crc = crc_add(crc_add(crc_add(crc, type), lo), hi);
  if (n > sizeof rxbuf) return -2;
  for (unsigned i = 0; i < n; i++) { rxbuf[i] = get_byte(); crc = crc_add(crc, rxbuf[i]); }
  uint16_t got = get_byte();
  got |= (uint16_t)get_byte() << 8;
  *len = n;
  return got == crc ? type : -1;
}

static void display(uint32_t n, uint32_t leds) { GPIO_OUT = (n << 16) | leds; }

static void timer_off(void)
{
  TMR_CTRL = 0;
  TMR_FLAG = 1;
  (void)TMR_FLAG;
  __asm__ volatile ("csrw mie, zero");
}

/* ---- the interrupt handler (called from the assembly entry with every register saved) ---- */
static uint32_t next_period(void)
{
  uint32_t used = rd_mcycle() - C->t_start, rem = C->budget - used, p;
  if (C->irq_on) {
    uint32_t x = C->lfsr;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    C->lfsr = x;
    p = C->irq_min + (x & C->irq_mask);
  } else p = rem;
  return p > rem ? rem : (p ? p : 1);
}

/* returns non-zero when the watchdog has fired (the assembly entry then reports a HANG and never returns to the program) */
uint32_t soak_irq(void)
{
  uint32_t used = rd_mcycle() - C->t_start;
  if (used >= C->budget) { C->hang_pc = C->mepc; return 1; }
  C->intr++;
  uint32_t p = next_period();
  TMR_COUNT = 0;
  TMR_CMP = p;
  TMR_FLAG = 1;
  (void)TMR_FLAG;                      /* an uncached store is posted: read back so mret cannot race it */
  return 0;
}

/* ---- results ---- */
static void send_result(uint32_t status, uint32_t cyc, uint32_t ins, const uint32_t *hpm1)
{
  volatile uint32_t *sig = (volatile uint32_t *)run_sig_addr;
  uint32_t n = run_sig_words;
  /* ROM integrity: the text must still hash to what it did at boot */
  rom_ok = sig_hash((const volatile uint32_t *)__rom_text_start, (uint32_t)(__rom_text_end - __rom_text_start) / 4) == rom_hash0;
  uint8_t *p = txbuf;
  p[0] = (uint8_t)status; p[1] = (uint8_t)rom_ok; p[2] = p[3] = 0;
  put_u32(p + 4, cyc); put_u32(p + 8, ins); put_u32(p + 12, C->intr);
  put_u32(p + 16, sig_hash(sig, n));
  put_u32(p + 20, status == 2 ? C->mcause : C->hang_pc);
  put_u32(p + 24, C->lfsr); put_u32(p + 28, n);
  for (int i = 0; i < 14; i++) put_u32(p + 32 + 4 * i, hpm1[i] - hpm0[i]);
  for (uint32_t i = 0; i < n; i++) put_u32(p + 88 + 4 * i, sig[i]);
  nprog++;
  send(R_RESULT, p, 88 + 4 * n);
  display(nprog, 0x0001);
}

void soak_done(void)                   /* entered through ROM_DONE */
{
  uint32_t cyc1 = rd_mcycle(), ins1 = rd_minstret(), h1[14];
  hpm_read(h1);
  timer_off();
  send_result(0, cyc1 - cyc0, ins1 - ins0, h1);
  loader_loop();
}

void soak_hang(void)                   /* the watchdog fired */
{
  uint32_t cyc1 = rd_mcycle(), ins1 = rd_minstret(), h1[14];
  hpm_read(h1);
  timer_off();
  send_result(1, cyc1 - cyc0, ins1 - ins0, h1);
  loader_loop();
}

void soak_fatal(void)                  /* a trap in the ROM's own code, or no program running */
{
  uint32_t cause;
  __asm__ volatile ("csrr %0, mcause" : "=r"(cause));
  C->mcause = cause;
  uint32_t h1[14];
  hpm_read(h1);
  timer_off();
  send_result(2, 0, 0, h1);
  loader_loop();
}

/* ---- the loader ---- */
static void do_run(unsigned n)
{
  if (n != 32) { nak(E_LEN); return; }
  uint32_t entry = get_u32(rxbuf), exc = get_u32(rxbuf + 4), sig = get_u32(rxbuf + 8), words = get_u32(rxbuf + 12);
  uint32_t seed = get_u32(rxbuf + 16), imin = get_u32(rxbuf + 20), imask = get_u32(rxbuf + 24), budget = get_u32(rxbuf + 28);
  if (entry < PROG_LO || entry >= PROG_HI || exc < PROG_LO || exc >= PROG_HI || (exc & 3) || (entry & 1) ||
      sig < PROG_LO || (sig & 3) || words == 0 || words > 512 || sig + 4 * words > PROG_HI || budget < 1000) { nak(E_RANGE); return; }
  run_sig_addr = sig; run_sig_words = words;
  C->intr = 0; C->hang_pc = 0;
  C->lfsr = seed; C->irq_on = seed != 0; C->irq_min = imin ? imin : 1000; C->irq_mask = imask; C->budget = budget;
  /* the `j exc` at exc_jump: JAL x0, (exc - &exc_jump) */
  extern char exc_jump[];
  int32_t off = (int32_t)(exc - (uint32_t)exc_jump);
  uint32_t u = (uint32_t)off;
  uint32_t jal = 0x6F | ((u >> 12 & 0xFF) << 12) | ((u >> 11 & 1) << 20) | ((u >> 1 & 0x3FF) << 21) | ((u >> 20 & 1) << 31);
  patch_exc(jal);
  display(nprog, 0x0003);
  C->t_start = rd_mcycle();
  uint32_t period = next_period();
  TMR_CTRL = 0; TMR_PRE = 0; TMR_COUNT = 0; TMR_CMP = period; TMR_FLAG = 1; (void)TMR_FLAG;
  hpm_read(hpm0);
  cyc0 = rd_mcycle(); ins0 = rd_minstret();
  C->t_start = cyc0;
  TMR_CTRL = 1;
  launch(entry);
}

void loader_loop(void)
{
  extern char exc_jump[];
  for (;;) {
    unsigned n = 0;
    int type = recv(&n);
    if (type == -1) { nak(E_CRC); continue; }
    if (type == -2) { nak(E_LEN); continue; }
    switch (type) {
    case T_PING: {
      uint8_t h[6] = { 'S', VERSION, (uint8_t)rom_ok, (uint8_t)((GPIO_IN >> 14) & 1), 128, 0 };
      send(R_HELLO, h, 6);
      break;
    }
    case T_LOAD: {
      if (n < 5) { nak(E_LEN); break; }
      uint32_t a = get_u32(rxbuf), len = n - 4;
      if (a < PROG_LO || a + len > PROG_HI) { nak(E_RANGE); break; }
      if ((a & 3) == 0 && (len & 3) == 0) {
        volatile uint32_t *d = (volatile uint32_t *)a;
        for (uint32_t i = 0; i < len / 4; i++) d[i] = get_u32(rxbuf + 4 + 4 * i);
      } else {
        volatile uint8_t *d = (volatile uint8_t *)a;
        for (uint32_t i = 0; i < len; i++) d[i] = rxbuf[4 + i];
      }
      uint8_t r[6]; put_u32(r, a); r[4] = (uint8_t)len; r[5] = (uint8_t)(len >> 8);
      send(R_ACK, r, 6);
      break;
    }
    case T_RUN:
      do_run(n);                       /* returns only if the request was refused */
      break;
    case T_PEEK: {
      if (n != 6) { nak(E_LEN); break; }
      uint32_t a = get_u32(rxbuf), w = rxbuf[4] | (uint32_t)rxbuf[5] << 8;
      if ((a & 3) || a < PROG_LO || w > 256 || a + 4 * w > PROG_HI) { nak(E_RANGE); break; }
      for (uint32_t i = 0; i < w; i++) put_u32(txbuf + 4 * i, ((volatile uint32_t *)a)[i]);
      send(R_MEM, txbuf, 4 * w);
      break;
    }
    case T_LED: {
      if (n != 4) { nak(E_LEN); break; }
      GPIO_OUT = get_u32(rxbuf);
      uint8_t r[6] = {0};
      send(R_ACK, r, 6);
      break;
    }
    case T_BAUD: {
      if (n != 2) { nak(E_LEN); break; }
      uint32_t d = rxbuf[0] | (uint32_t)rxbuf[1] << 8;
      uint8_t r[6] = { rxbuf[0], rxbuf[1], 0, 0, 0, 0 };
      send(R_ACK, r, 6);
      while (UART_STATUS & 1) ;        /* the ACK is still being shifted out at the old rate */
      for (volatile int i = 0; i < 2000; i++) ;
      UART_DIV = d;
      break;
    }
    default:
      nak(E_TYPE);
    }
    (void)exc_jump;
  }
}

void rom_main(void)
{
  DEMO_CODE('S', 'o');
  GPIO_DIR = 0xFFFFFFFFu;
  C->intr = 0; C->lfsr = 0; C->irq_on = 0; C->mcause = 0; C->hang_pc = 0; C->t_start = 0; C->budget = 0x7FFFFFFF;
  rom_hash0 = sig_hash((const volatile uint32_t *)__rom_text_start, (uint32_t)(__rom_text_end - __rom_text_start) / 4);
  rom_ok = 1;
  run_sig_addr = PROG_LO; run_sig_words = 0;
  nprog = 0;
  if (!((GPIO_IN >> 14) & 1)) {        /* SW14 down: not soaking */
    display(0x50AC, 0x0000);
    puts_("soak ROM: SW14 is down, idle (raise SW14 and press CPU_RESET to load programs)\r\n");
    for (;;) ;
  }
  display(0x50AC, 0x0001);
  uint8_t h[6] = { 'S', VERSION, 1, 1, 128, 0 };
  send(R_HELLO, h, 6);
  loader_loop();
}
