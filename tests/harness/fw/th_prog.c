/*
 * th_prog.c — the program the harness' top-level test runs (tests/harness/tb_harness_top.v), HARNESS_EN = 1.
 *
 * It prints 'B' (the banner) at every start, counts its starts in MODE (a harness register that survives a soft reset),
 * checks the MMIO path (ID, MODE), and then loops forever copying what the core reads at GPIO_IN into MBOX1 and the
 * snapshot's cycle word into MBOX2, so the host can see through the harness what the core sees.
 */
#include <stdint.h>

#define GPIO_BASE   0x20000000u
#define UART_BASE   0x20000100u
#define TH_BASE     0x20000800u
#define GPIO_OUT    (*(volatile uint32_t *)(GPIO_BASE + 0x00))
#define GPIO_IN     (*(volatile uint32_t *)(GPIO_BASE + 0x04))
#define GPIO_DIR    (*(volatile uint32_t *)(GPIO_BASE + 0x08))
#define UART_TX     (*(volatile uint32_t *)(UART_BASE + 0x00))
#define UART_STATUS (*(volatile uint32_t *)(UART_BASE + 0x08))
#define TH_ID       (*(volatile uint32_t *)(TH_BASE + 0x00))
#define TH_MODE     (*(volatile uint32_t *)(TH_BASE + 0x0C))
#define TH_SNAP     (*(volatile uint32_t *)(TH_BASE + 0x1C))
#define TH_MBOX0    (*(volatile uint32_t *)(TH_BASE + 0x40))
#define TH_MBOX1    (*(volatile uint32_t *)(TH_BASE + 0x44))
#define TH_MBOX2    (*(volatile uint32_t *)(TH_BASE + 0x48))
#define TH_MBOX3    (*(volatile uint32_t *)(TH_BASE + 0x4C))
#define TH_PERF0    (*(volatile uint32_t *)(TH_BASE + 0x80))

int main(void) {
  while (UART_STATUS & 1) ;
  UART_TX = 'B';
  GPIO_DIR = 0xFFFFFFFFu;
  TH_MODE = TH_MODE + 1;                 /* starts since the board reset */
  TH_MBOX0 = TH_ID;                      /* the CPU reads the harness by MMIO */
  TH_MBOX3 = 0x600D0000u | (TH_MODE & 0xFFFFu);
  for (;;) {
    uint32_t v = GPIO_IN;
    TH_MBOX1 = v;
    GPIO_OUT = (v & 0xFFFFu) | 0x00AB0000u;
    TH_SNAP = 1;
    TH_MBOX2 = TH_PERF0;                 /* minstret at the capture */
  }
}
