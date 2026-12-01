/*
 * bringup.c — the first program on the board, and the same ELF in simulation.
 *
 * It climbs the bring-up ladder from software's side: show a value on the LEDs and the 7-segment display
 * (first retirement), print a line over the UART, then time three small kernels with the core's own
 * counters (mcycle, minstret) and print the counts. The kernels run with the UART idle, so the counts do
 * not depend on the baud rate, and they must equal the simulation's, cycle for cycle.
 */
#include <stdint.h>

#define GPIO_BASE   0x20000000u
#define UART_BASE   0x20000100u
#define GPIO_OUT    (*(volatile uint32_t *)(GPIO_BASE + 0x00))
#define GPIO_IN     (*(volatile uint32_t *)(GPIO_BASE + 0x04))
#define GPIO_DIR    (*(volatile uint32_t *)(GPIO_BASE + 0x08))
/* the running-demo code on the 7-segment display: two ASCII characters, see doc/board_bringup.md */
#define DEMO_CODE(a, b) (*(volatile uint32_t *)0x20000410u = ((uint32_t)(a) << 8) | (uint32_t)(b))
#define UART_TX     (*(volatile uint32_t *)(UART_BASE + 0x00))
#define UART_STATUS (*(volatile uint32_t *)(UART_BASE + 0x08))   /* bit 0: tx busy */

static inline uint32_t rd_cycle(void)   { uint32_t v; __asm__ volatile ("csrr %0, mcycle"   : "=r"(v)); return v; }
static inline uint32_t rd_instret(void) { uint32_t v; __asm__ volatile ("csrr %0, minstret" : "=r"(v)); return v; }

static void putc_(char c) { while (UART_STATUS & 1) ; UART_TX = (uint8_t)c; }
static void puts_(const char *s) { while (*s) putc_(*s++); }
static void put_dec(uint32_t v) {
  char b[11]; int n = 0;
  do { b[n++] = '0' + v % 10; v /= 10; } while (v);
  while (n) putc_(b[--n]);
}

/* ---- three kernels: a table-free CRC-32, a 32-tap FIR, a loop of divides ---- */
static uint8_t  buf[512];
static int16_t  x[96], h[32];
static uint32_t sink;

static uint32_t crc32_run(void) {
  uint32_t crc = 0xFFFFFFFFu;
  for (int i = 0; i < 512; i++) {
    crc ^= buf[i];
    for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & -(crc & 1));
  }
  return ~crc;
}
static int32_t fir_run(void) {
  int32_t acc = 0;
  for (int n = 0; n < 64; n++) {
    int32_t s = 0;
    for (int k = 0; k < 32; k++) s += (int32_t)h[k] * x[n + 31 - k];
    acc += s >> 8;
  }
  return acc;
}
static uint32_t div_run(void) {
  uint32_t a = 0, v = 1000003u;
  for (int i = 1; i <= 64; i++) { a += v / (uint32_t)i + v % (uint32_t)(i + 1); v = v * 5u + 1u; }
  return a;
}

typedef uint32_t (*kernel_t)(void);
static uint32_t k_crc(void) { return crc32_run(); }
static uint32_t k_fir(void) { return (uint32_t)fir_run(); }
static uint32_t k_div(void) { return div_run(); }

static void hex8(uint32_t v) { for (int i = 28; i >= 0; i -= 4) putc_("0123456789abcdef"[(v >> i) & 15]); }

int main(void) {
  DEMO_CODE('d', '0');
  GPIO_DIR = 0xFFFF0000u | 0xFFFFu;          /* LEDs and display are outputs; the switches and buttons read back */
  GPIO_OUT = 0xB001u << 16 | 0x00FFu;         /* rung "first retirement": display b001, eight LEDs */
  for (int i = 0; i < 512; i++) buf[i] = (uint8_t)(i * 7 + 3);
  for (int i = 0; i < 96; i++) x[i] = (int16_t)((i * 37) & 0x3FF) - 512;
  for (int i = 0; i < 32; i++) h[i] = (int16_t)(i * 11 - 160);

  puts_("BRV32P up\r\n");
  static const char *const name[3] = { "crc32", "fir", "div" };
  kernel_t k[3] = { k_crc, k_fir, k_div };
  uint32_t last = 0;
  for (int i = 0; i < 3; i++) {
    uint32_t c0 = rd_cycle(), n0 = rd_instret();
    uint32_t r = k[i]();
    uint32_t c1 = rd_cycle(), n1 = rd_instret();
    sink += r;
    puts_(name[i]); puts_(" cycles="); put_dec(c1 - c0);
    puts_(" instret="); put_dec(n1 - n0);
    puts_(" result="); hex8(r); puts_("\r\n");
    last = c1 - c0;
  }
  puts_("DONE\r\n");
  GPIO_OUT = ((last & 0xFFFFu) << 16) | 0x5555u;   /* the last kernel's cycles, low 16 bits, on the display */
  for (;;) {                                        /* echo the switches on the LEDs: the board is alive */
    uint32_t sw = GPIO_IN & 0xFFFFu;
    GPIO_OUT = ((last & 0xFFFFu) << 16) | sw;
  }
  return 0;
}
