/*
 * secboot_rom.c — the boot ROM of the secure-boot demo (doc/secure_boot.md).
 *
 * Measure the application image and hand its SHA-256 to the write-once fuse block (rtl/periph/secboot_fuse.v),
 * whose hardware compares it with the reference; jump to the image only if they match, otherwise halt with the fuse STATUS = 2
 * (the board top level lights the red LED) and a message on the UART.
 *
 * Build-time constants (run_secboot.sh): APP_BASE, APP_LEN (bytes hashed), and either USE_ZKNH (SHA-256 with the
 * Zknh instructions, sha256_zk) or not (plain RV32IMC, sha256).
 */
#include <stdint.h>
#include "bench.h"

#define FUSE_BASE   0x20000300UL
#define UART_BASE   0x20000100UL
#define FUSE_CAND(i) (*(volatile uint32_t *)(FUSE_BASE + 0x40 + 4 * (i)))
#define FUSE_STATUS  (*(volatile uint32_t *)(FUSE_BASE + 0x20))
#define UART_TX      (*(volatile uint32_t *)(UART_BASE + 0x0))
#define UART_STATUS  (*(volatile uint32_t *)(UART_BASE + 0x8))

#ifdef USE_ZKNH
void sha256_zk(const uint8_t *msg, int len, uint32_t h[8]);
#define SHA256 sha256_zk
#else
void sha256(const uint8_t *msg, int len, uint32_t h[8]);
#define SHA256 sha256
#endif

extern volatile uint64_t tohost;                /* the simulation's end-of-test word (crt.S); harmless on a board */

static void putc_(char c)
{
  while (UART_STATUS & 1) ;                     /* tx_busy */
  UART_TX = (uint32_t)c;
}

static void puts_(const char *s) { while (*s) putc_(*s++); }

static void puthex(uint32_t v)
{
  for (int i = 28; i >= 0; i -= 4) putc_("0123456789abcdef"[(v >> i) & 15]);
}

static inline uint32_t mcycle(void)
{
  uint32_t c;
  __asm__ volatile ("csrr %0, mcycle" : "=r"(c));
  return c;
}

void boot_main(void)
{
  uint32_t h[8];
  FUSE_STATUS = 0;                              /* running */
  BENCH_MARK(0);
  uint32_t t0 = mcycle();
  SHA256((const uint8_t *)APP_BASE, APP_LEN, h);
  uint32_t t1 = mcycle();
  BENCH_MARK(1);

  /* The comparison is the fuse block's, in hardware: hand it the digest and ask for BOOTED; it grants that only
     if the digest equals the reference (status 1), otherwise it refuses (status 2). The status gates the
     instruction fetch outside this ROM (rtl/periph/secboot_gate.v). */
  for (int i = 0; i < 8; i++)
    FUSE_CAND(i) = h[i];
  FUSE_STATUS = 1;

#ifdef ROGUE_JUMP
  /* test only (run_secboot.sh -r): a ROM with a bug or an attacker's patch that jumps anyway. The fetch gate must
     still stop the application from running: the core waits at the first fetch outside the ROM. */
  ((void (*)(void))APP_BASE)();
#endif
  puts_("secboot: hash ");
  puthex(h[0]);
  puts_(" cycles ");
  puthex(t1 - t0);
  if (FUSE_STATUS == 1) {
    puts_(" BOOT\r\n");
    __asm__ volatile ("fence.i");
    ((void (*)(void))APP_BASE)();
  }
  puts_(" REFUSED\r\n");
  FUSE_STATUS = 2;                              /* already 2: the red LED (a no-op write, kept for clarity) */
  tohost = (0x5ECull << 1) | 1;                 /* simulation only: ends the run, reported as "case 1516" */
  for (;;) ;
}
