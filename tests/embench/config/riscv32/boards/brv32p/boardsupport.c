/*
 * boardsupport.c — Embench board support for BRV32P: start_trigger and
 * stop_trigger read mcycle, and also retire BENCH_MARK 0 and 1 so the
 * testbench measures the same window (+marks=) and the CPI breakdown can
 * find it. After the stop, outside the timed window, stop_trigger prints
 * "mcycle <start> <stop>" through the testbench's character sink
 * (+console=), which run_brv32p.py reads.
 *
 * _exit (for the C library's exit()) reports through tohost.
 *
 * EMBENCH_SIZE_BUILD (the size build, never run): no printing and no _exit,
 * so the measured .text is the benchmark, Embench's support and the triggers.
 *
 * LOCKSTEP_CLOCK: the two reads give 0, through an instruction of the same
 * length, for a comparison with Spike (whose mcycle differs).
 */
#include <support.h>
#include "bench.h"

volatile unsigned int brv32p_console __attribute__((section(".tohost")));
static volatile unsigned int t_start, t_stop;

static inline unsigned int
read_mcycle(void)
{
  unsigned int t;
#ifdef LOCKSTEP_CLOCK
  __asm__ volatile(".option push\n.option norvc\naddi %0, zero, 0\n.option pop" : "=r"(t));
#else
  __asm__ volatile("csrr %0, mcycle" : "=r"(t));
#endif
  return t;
}

#ifndef EMBENCH_SIZE_BUILD
static void
put_str(const char *s)
{
  while (*s)
    brv32p_console = (unsigned char)*s++;
}

static void
put_dec(unsigned int v)
{
  char buf[11];
  int i = 10;
  buf[i] = 0;
  do {
    buf[--i] = (char)('0' + v % 10);
    v /= 10;
  } while (v);
  put_str(&buf[i]);
}
#endif

void
initialise_board(void)
{
}

void __attribute__((noinline)) __attribute__((externally_visible))
start_trigger(void)
{
  BENCH_MARK(0);
  t_start = read_mcycle();
}

void __attribute__((noinline)) __attribute__((externally_visible))
stop_trigger(void)
{
  t_stop = read_mcycle();
  BENCH_MARK(1);
#ifndef EMBENCH_SIZE_BUILD
  put_str("mcycle ");
  put_dec(t_start);
  put_str(" ");
  put_dec(t_stop);
  put_str("\n");
#endif
}

/* The C library's exit() (nettle-aes and nettle-sha256 link it) ends here:
   report through tohost as crt.S does (0: pass, n: fail case n). Not in the
   size build, which has no crt.S and so no tohost. */
#ifndef EMBENCH_SIZE_BUILD
extern volatile unsigned long long tohost;

void __attribute__((noreturn))
_exit(int code)
{
  *(volatile unsigned int *)&tohost = code ? (((unsigned int)code << 1) | 1) : 1;
  for (;;)
    ;
}
#endif
