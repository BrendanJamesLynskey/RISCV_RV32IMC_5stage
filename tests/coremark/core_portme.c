/*
 * core_portme.c — CoreMark port to bare-metal BRV32P: timing from mcycle,
 * markers for the testbench, and the character sink ee_printf writes to.
 * Written after EEMBC's barebones template (Apache-2.0).
 *
 * The timed region is exactly what CoreMark times, from start_time() to
 * stop_time(). Each also retires a BENCH_MARK (0 at the start, 1 at the end),
 * so the testbench's +marks=, +stats= and the CPI breakdown see the same
 * window as mcycle. No output happens inside the region: CoreMark prints
 * only before start_time() and after stop_time().
 *
 * LOCKSTEP_CLOCK (run_coremark.sh LOCKSTEP=1): the clock reads return 0
 * instead of mcycle, through an instruction of the same length, so the
 * program has the same addresses and the same instructions everywhere else
 * and its stores match Spike's (Spike's mcycle counts instructions, so a
 * stored mcycle value would differ at the first store).
 */
#include "coremark.h"
#include "core_portme.h"
#include "bench.h"

#if VALIDATION_RUN
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PERFORMANCE_RUN
volatile ee_s32 seed1_volatile = 0x0;
volatile ee_s32 seed2_volatile = 0x0;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PROFILE_RUN
volatile ee_s32 seed1_volatile = 0x8;
volatile ee_s32 seed2_volatile = 0x8;
volatile ee_s32 seed3_volatile = 0x8;
#endif
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

/* The character sink: the testbench prints the low byte of every store to it
   (+console=<address of brv32p_console>). It sits next to tohost. */
volatile ee_u32 brv32p_console __attribute__((section(".tohost")));

#ifdef BRV32P_BOARD
/* On the board (fpga/coremark/build.sh) the characters go to the UART
   (board/sw/bringup.c has the same registers); all of them are sent before
   start_time() or after stop_time(), so the UART is idle in the timed region. */
#define BRV32P_UART_TX     (*(volatile ee_u32 *)0x20000100u)
#define BRV32P_UART_STATUS (*(volatile ee_u32 *)0x20000108u) /* bit 0: tx busy */
void
brv32p_putchar(char c)
{
    if (c == '\n')
        brv32p_putchar('\r');
    while (BRV32P_UART_STATUS & 1)
        ;
    BRV32P_UART_TX = (ee_u8)c;
}
#else
void
brv32p_putchar(char c)
{
    brv32p_console = (ee_u8)c;
}
#endif

static inline CORETIMETYPE
barebones_clock(void)
{
    CORETIMETYPE t;
#ifdef LOCKSTEP_CLOCK
    __asm__ volatile(".option push\n.option norvc\naddi %0, zero, 0\n.option pop" : "=r"(t));
#else
    __asm__ volatile("csrr %0, mcycle" : "=r"(t));
#endif
    return t;
}

static CORETIMETYPE start_time_val, stop_time_val;

void
start_time(void)
{
    BENCH_MARK(0);
    start_time_val = barebones_clock();
}

void
stop_time(void)
{
    stop_time_val = barebones_clock();
    BENCH_MARK(1);
}

CORE_TICKS
get_time(void)
{
    return (CORE_TICKS)(stop_time_val - start_time_val);
}

secs_ret
time_in_secs(CORE_TICKS ticks)
{
    return (secs_ret)(ticks / BRV32P_CLOCK_HZ);
}

ee_u32 default_num_contexts = 1;

void
portable_init(core_portable *p, int *argc, char *argv[])
{
    (void)argc;
    (void)argv;
    if (sizeof(ee_ptr_int) != sizeof(ee_u8 *))
        ee_printf("ERROR! Please define ee_ptr_int to a type that holds a pointer!\n");
    if (sizeof(ee_u32) != 4)
        ee_printf("ERROR! Please define ee_u32 to a 32b unsigned type!\n");
    p->portable_id = 1;
}

void
portable_fini(core_portable *p)
{
    p->portable_id = 0;
}

/* No C library: what GCC may call for block copies and clears. The loops are
   kept as loops (GCC would otherwise turn them back into calls to themselves). */
__attribute__((optimize("no-tree-loop-distribute-patterns"))) void *
memset(void *s, int c, size_t n)
{
    unsigned char *d = s;
    while (n--)
        *d++ = (unsigned char)c;
    return s;
}

__attribute__((optimize("no-tree-loop-distribute-patterns"))) void *
memcpy(void *dst, const void *src, size_t n)
{
    unsigned char       *d = dst;
    const unsigned char *s = src;
    while (n--)
        *d++ = *s++;
    return dst;
}
