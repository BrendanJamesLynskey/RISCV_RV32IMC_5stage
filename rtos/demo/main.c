/*
 * main.c — FreeRTOS demo on BRV32P: tasks at different priorities, a UART-RX interrupt feeding a queue, a
 * periodic DSP task (an FIR on dmac.lp), a software timer, and the tick and context-switch time measured
 * with mcycle. One ELF runs on QEMU (-M brv32p), on the RTL in simulation and on the board.
 *
 * Output lines starting with "~" carry cycle counts, which differ between platforms; every other line is
 * the same text on all of them (rtos/compare_uart.py). Lines are tagged [ctl] [tmr] [fir] [dsp] [rx]; the
 * order inside one tag is defined, the order between tags depends on timing.
 *
 *   priority  task     what
 *   6         Tmr Svc  the kernel's timer task: runs the software timer's callback
 *   5         rx       blocks on the queue the UART-RX interrupt fills
 *   4         dsp      woken by the FIR in the middle of each output: uses the accumulator, address registers and loop too
 *   3         fir      every 22 ticks: a 64-tap, 48-output Q15 FIR with dmac.lp, ~1.2 ticks long
 *   4         ctl      sequence, the checks, the end (not starved by the FIR, so its tick numbers are the same everywhere)
 *   1         console  prints queued log lines on the UART (the only task that writes to it)
 */
#include <stdint.h>
#include <stddef.h>
#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"
#include "timers.h"
#include "brv32p_rtos.h"

#define UART_BASE   0x20000100UL
#define UART_TX     (*(volatile uint32_t *)(UART_BASE + 0x00))
#define UART_STATUS (*(volatile uint32_t *)(UART_BASE + 0x08))
#define UART_CLKDIV (*(volatile uint32_t *)(UART_BASE + 0x0C))
#ifndef DEMO_UART_CLKDIV
#define DEMO_UART_CLKDIV 8            /* nine clocks a bit: simulation. The board build sets 867 (115200 baud at 100 MHz) */
#endif

extern volatile uint32_t tohost;

static inline uint32_t mcycle(void)
{
  uint32_t c;
  __asm__ volatile ("csrr %0, mcycle" : "=r" (c));
  return c;
}

/* ---- end of run ---- */
static void uart_drain(void) { while( UART_STATUS & 1u ) { } }
void brv_fail( uint32_t n ) { uart_drain(); tohost = ( n << 1 ) | 1u; for( ;; ) { } }
void brv_pass( void )       { uart_drain(); tohost = 1u; for( ;; ) { } }

/* ---- minimal libc: the kernel needs these, and there is no C library ---- */
void *memset( void *d, int c, size_t n ) { uint8_t *p = d; while( n-- ) *p++ = ( uint8_t ) c; return d; }
void *memcpy( void *d, const void *s, size_t n ) { uint8_t *p = d; const uint8_t *q = s; while( n-- ) *p++ = *q++; return d; }
int memcmp( const void *a, const void *b, size_t n )
{
  const uint8_t *p = a, *q = b;
  for( ; n; n--, p++, q++ ) if( *p != *q ) return *p - *q;
  return 0;
}
size_t strlen( const char *s ) { size_t n = 0; while( s[n] ) n++; return n; }

/* ---- UART output (polled) and a tiny printf: %u %x %c %s ---- */
static void uart_putc( char c )
{
  while( UART_STATUS & 1u ) { }
  UART_TX = ( uint32_t ) c;
}
static void uart_puts( const char *s ) { while( *s ) uart_putc( *s++ ); }
static void put_num( uint32_t v, uint32_t base )
{
  char b[10]; int i = 0;
  do { uint32_t d = v % base; b[i++] = ( char ) ( d < 10 ? '0' + d : 'a' + d - 10 ); v /= base; } while( v );
  while( i ) uart_putc( b[--i] );
}
static void kprintf( const char *f, uint32_t a, uint32_t b, uint32_t c )
{
  uint32_t args[3] = { a, b, c }; int k = 0;
  for( ; *f; f++ )
  {
    if( *f != '%' ) { uart_putc( *f ); continue; }
    f++;
    switch( *f )
    {
      case 'u': put_num( args[k++], 10 ); break;
      case 'x': uart_puts( "0x" ); put_num( args[k++], 16 ); break;
      case 'c': uart_putc( ( char ) args[k++] ); break;
      case 's': uart_puts( ( const char * ) args[k++] ); break;
      default:  uart_putc( *f ); break;
    }
  }
  uart_putc( '\n' );
}

/* ---- the log queue: tasks send {format, three numbers}; the console task prints ---- */
typedef struct { const char *fmt; uint32_t a, b, c; } log_t;
static QueueHandle_t log_q;
static void logf( const char *fmt, uint32_t a, uint32_t b, uint32_t c )
{
  log_t m = { fmt, a, b, c };
  xQueueSend( log_q, &m, portMAX_DELAY );
}
static void console_task( void *p )
{
  log_t m;
  ( void ) p;
  for( ;; )
  {
    xQueueReceive( log_q, &m, portMAX_DELAY );
    kprintf( m.fmt, m.a, m.b, m.c );
  }
}

/* ---- Xbrvdsp from C (doc/dsp_extension.md) ---- */
#define AR_SET(n, p)  __asm__ volatile (".insn r CUSTOM_1, 0, 0, x" #n ", %0, x0" :: "r" (p) : "memory")
#define AR_CFG(n, s)  __asm__ volatile (".insn r CUSTOM_1, 0, 1, x" #n ", %0, x0" :: "r" (s))
static inline void acc_set( int32_t a ) { __asm__ volatile (".insn r CUSTOM_0, 0, 4, x0, %0, x0" :: "r" (a)); }
static inline void dmac( int32_t a, int32_t b ) { __asm__ volatile (".insn r CUSTOM_0, 0, 1, x0, %0, %1" :: "r" (a), "r" (b)); }
static inline int32_t acc_rdh15( void ) { int32_t r; __asm__ volatile (".insn r CUSTOM_0, 2, 0, %0, x0, x15" : "=r" (r)); return r; }
static inline int32_t acc_rdl( void )   { int32_t r; __asm__ volatile (".insn r CUSTOM_0, 3, 0, %0, x0, x0" : "=r" (r)); return r; }

#define FIR_TAPS 64
#define FIR_OUTS 48
static int16_t fir_x[FIR_OUTS + FIR_TAPS + 8] __attribute__((aligned(4)));
static int16_t fir_h[FIR_TAPS + 4]            __attribute__((aligned(4)));
static int16_t fir_hs[FIR_TAPS + 4]           __attribute__((aligned(4)));
static int16_t fir_y[FIR_OUTS], fir_ref[FIR_OUTS];

/* plain C reference, computed once before the scheduler starts */
static void fir_ref_calc( void )
{
  for( int n = 0; n < FIR_OUTS; n++ )
  {
    int32_t acc = 1 << 14;
    for( int k = 0; k < FIR_TAPS; k++ ) acc += ( int32_t ) fir_h[k] * fir_x[n + k];
    acc >>= 15;
    if( acc > 32767 ) acc = 32767;
    if( acc < -32768 ) acc = -32768;
    fir_ref[n] = ( int16_t ) acc;
  }
}

/* the dmac.lp loop of tests/bench/dsp.c: count x (four lw.a, a dmac, a dmac.lp) */
static inline void dmac_loop( int count )
{
  __asm__ volatile (
    ".balign 4\n\t"
    ".insn i CUSTOM_1, 6, x0, %0, 0\n\t"          /* lp.setup count */
    ".insn i CUSTOM_1, 2, t0, x0, 0\n\t"          /* lw.a t0, ar0 */
    ".insn i CUSTOM_1, 2, t1, x0, 1\n\t"          /* lw.a t1, ar1 */
    ".insn i CUSTOM_1, 2, t2, x0, 0\n\t"
    ".insn i CUSTOM_1, 2, t3, x0, 1\n\t"
    ".insn r CUSTOM_0, 0, 1, x0, t0, t1\n\t"      /* dmac */
    ".insn r CUSTOM_0, 0, 0x41, x0, t2, t3"       /* dmac.lp: end of the body */
    :: "r" (count) : "t0", "t1", "t2", "t3", "memory" );
}

static TaskHandle_t dsp_handle;
static volatile uint32_t fir_preempt;              /* 0 for the first run (the kernel alone), 1 after: the dsp task then preempts it */

/* the dmac.lp FIR of tests/bench/dsp.c (fir_q15_lp): two taps per dmac, odd outputs from a copy of the
   coefficients shifted by one place so that every load is an aligned word */
static void fir_lp( void )
{
  fir_hs[0] = 0;
  for( int k = 0; k < FIR_TAPS; k++ ) fir_hs[k + 1] = fir_h[k];
  fir_hs[FIR_TAPS + 1] = fir_hs[FIR_TAPS + 2] = fir_hs[FIR_TAPS + 3] = 0;
  AR_CFG( 0, 4 );
  AR_CFG( 1, 4 );
  for( int n = 0; n < FIR_OUTS; n++ )
  {
    int odd = n & 1;
    AR_SET( 0, fir_x + n - odd );
    AR_SET( 1, odd ? fir_hs : fir_h );
    acc_set( 0 );
    int count = FIR_TAPS / 4 + odd;
    int first = count / 2;
    dmac_loop( first );
    /* The accumulator and both address registers are live here. Waking the dsp task (priority 4) switches to
       it, and it uses all of them; the FIR must find its own state when it runs again. */
    if( fir_preempt && ( n % 8 ) == 3 ) xTaskNotifyGive( dsp_handle );
    dmac_loop( count - first );
    fir_y[n] = ( int16_t ) acc_rdh15();
  }
}

/* ---- tasks ---- */
static TickType_t base_tick;                       /* all tick numbers in the log are relative to this */
static volatile uint32_t fir_runs, fir_bad, dsp_runs, dsp_bad, tmr_count, rx_count;
static char rx_text[8];
static TaskHandle_t ctl_handle;
static volatile uint32_t ctx_min, ctx_med, ctx_n;

#define REL() ( ( uint32_t ) ( xTaskGetTickCount() - base_tick ) )

static void fir_task( void *p )
{
  TickType_t last = base_tick + 21;                /* odd ticks, so the dsp task (even ticks) lands inside the FIR */
  ( void ) p;
  for( ;; )
  {
    TickType_t now = xTaskGetTickCount();
    if( ( int32_t ) ( last - now ) > 0 ) vTaskDelay( last - now );
    uint32_t t_rel = REL();
    uint32_t c0 = mcycle();
    fir_lp();
    uint32_t c1 = mcycle();
    uint32_t bad = 0, sum = 0;
    for( int n = 0; n < FIR_OUTS; n++ ) { if( fir_y[n] != fir_ref[n] ) bad++; sum = sum * 31u + ( uint16_t ) fir_y[n]; }
    uint32_t run = fir_runs + 1;
    if( run <= 2 )
    {
      logf( "[fir] run %u at tick %u: %u mismatches", run, t_rel, bad );
      logf( "~[fir] run %u: %u cycles for %u outputs", run, c1 - c0, FIR_OUTS );
      logf( "[fir] checksum run %u: %x", run, sum, 0 );
    }
    fir_bad += bad;                                /* counted last: ctl waits for fir_runs, and the lines above are queued by now */
    fir_preempt = 1;
    fir_runs = run;
    last += 22;
  }
}

/* The dsp task: woken by the FIR in the middle of an output (and every 2 ticks if not), it runs its own
   dmac.lp loop over the same registers with other data. If the context switch loses the accumulator, the
   address registers or the loop state, either this task's result or the FIR's goes wrong. */
static const int16_t dsp_a[8] __attribute__((aligned(4))) = { 1, 2, 3, 4, 5, 6, 7, 8 };
static const int16_t dsp_b[8] __attribute__((aligned(4))) = { 8, -7, 6, -5, 4, -3, 2, -1 };
static void dsp_task( void *p )
{
  int32_t expect = 0;
  for( int i = 0; i < 8; i++ ) expect += dsp_a[i] * dsp_b[i];
  ( void ) p;
  for( ;; )
  {
    ulTaskNotifyTake( pdTRUE, 2 );
    AR_CFG( 0, 4 );
    AR_CFG( 1, 4 );
    AR_SET( 0, dsp_a );
    AR_SET( 1, dsp_b );
    acc_set( 0 );
    dmac_loop( 2 );
    if( acc_rdl() != expect ) dsp_bad++;
    dsp_runs++;
  }
}

static void rx_task( void *p )
{
  brv_rx_item_t it;
  ( void ) p;
  for( ;; )
  {
    xQueueReceive( brv_rx_queue, &it, portMAX_DELAY );
    uint32_t lat = mcycle() - it.stamp;
    if( rx_count < sizeof rx_text - 1 ) rx_text[rx_count] = ( char ) it.byte;
    rx_count++;
    logf( "[rx] byte %u = %x '%c'", rx_count, it.byte, it.byte );
    logf( "~[rx] byte %u: %u cycles from the interrupt to this task", rx_count, lat, 0 );
  }
}

static void tmr_cb( TimerHandle_t t )
{
  ( void ) t;
  tmr_count++;
  if( tmr_count <= 4 || tmr_count == 8 ) logf( "[tmr] expiry %u at tick %u", tmr_count, REL(), 0 );
}

/* Context-switch time: two tasks of equal priority yield to each other. A reads mcycle and yields (ECALL);
   B reads mcycle as its first act after the switch. The difference runs from A's csrr to B's csrr and
   covers: the ECALL trap, the context save, vTaskSwitchContext, the restore, MRET, and B's return path up to its csrr. */
#define CTX_N 32
static volatile uint32_t ctx_t, ctx_d[CTX_N];
static volatile uint32_t ctx_i, ctx_stop;
static void ping_task( void *p )
{
  ( void ) p;
  while( !ctx_stop ) { ctx_t = mcycle(); taskYIELD(); }
  vTaskDelete( NULL );
}
static void pong_task( void *p )
{
  ( void ) p;
  while( ctx_i < CTX_N )
  {
    uint32_t t = mcycle();
    ctx_d[ctx_i++] = t - ctx_t;
    ctx_t = mcycle();
    taskYIELD();
  }
  ctx_stop = 1;
  xTaskNotifyGive( ctl_handle );
  vTaskDelete( NULL );
}

static void ctx_report( void )
{
  /* a tick interrupt that lands inside a sample makes it long: take the minimum and the median */
  uint32_t v[CTX_N];
  for( int i = 0; i < CTX_N; i++ ) v[i] = ctx_d[i];
  for( int i = 1; i < CTX_N; i++ ) { uint32_t x = v[i]; int j = i - 1; while( j >= 0 && v[j] > x ) { v[j + 1] = v[j]; j--; } v[j + 1] = x; }
  ctx_min = v[0]; ctx_med = v[CTX_N / 2]; ctx_n = CTX_N;
  logf( "~[ctx] yield to an equal-priority task: min %u median %u cycles (n=%u)", ctx_min, ctx_med, ctx_n );
}

#define RX_EXPECT "RTOS"
static void ctl_task( void *p )
{
  ( void ) p;
  ctl_handle = xTaskGetCurrentTaskHandle();
  logf( "[ctl] start: %u tasks, tick %u Hz, DSP state in the context: %u", 7, configTICK_RATE_HZ, configBRV32P_SAVE_DSP );

  /* 1. context-switch time, before anything else runs */
  vTaskPrioritySet( NULL, 7 );                     /* so that creating ping does not start it before pong exists */
  xTaskCreate( ping_task, "ping", 96, NULL, 3, NULL );
  xTaskCreate( pong_task, "pong", 96, NULL, 3, NULL );
  vTaskPrioritySet( NULL, 2 );
  ulTaskNotifyTake( pdTRUE, portMAX_DELAY );
  vTaskPrioritySet( NULL, 4 );
  ctx_report();
  vTaskDelay( 2 );

  /* 2. the demo proper: every tick number from here is relative */
  TimerHandle_t tm = xTimerCreate( "tmr", 5, pdTRUE, NULL, tmr_cb );
  xTimerStart( tm, 0 );                            /* the timer task (priority 6) handles the command at once */
  base_tick = xTimerGetExpiryTime( tm ) - 5;       /* the tick the kernel took as the start: the same on every platform */
  xTaskCreate( rx_task,  "rx",  96,  NULL, 5, NULL );
  xTaskCreate( dsp_task, "dsp", 96,  NULL, 4, &dsp_handle );
  xTaskCreate( fir_task, "fir", 128, NULL, 3, NULL );

  vTaskDelay( base_tick + 50 - xTaskGetTickCount() );
  uint32_t tmr_now = tmr_count;
  logf( "[ctl] tick 50: %u timer expiries", tmr_now, 0, 0 );

  /* 3. the UART-RX interrupt: wait (bounded) for the four bytes the harness types */
  logf( "[ctl] ready: type %u characters on the UART (RTOS)", 4, 0, 0 );
  for( int i = 0; i < 3000 && rx_count < 4; i++ ) vTaskDelay( 1 );
  vTaskDelay( 3 );                                 /* let the rx task's lines out */
  logf( "[ctl] received %u bytes: '%s'", rx_count, ( uint32_t ) rx_text, 0 );

  /* 4. numbers */
  uint32_t n = brv_tick_n;
  logf( "~[tick] period %u cycles (mean over %u ticks, first interrupt to last)", n > 1 ? ( brv_tick_last - brv_tick_first ) / ( n - 1 ) : 0, n, 0 );
  logf( "~[tick] handler, C part, no switch: %u cycles (n=%u)", brv_isr_nosw_n ? brv_isr_nosw_sum / brv_isr_nosw_n : 0, brv_isr_nosw_n, 0 );
  logf( "~[tick] handler, C part, with a switch: %u cycles (n=%u)", brv_isr_sw_n ? brv_isr_sw_sum / brv_isr_sw_n : 0, brv_isr_sw_n, 0 );
  for( int i = 0; i < 400 && fir_runs < 2; i++ ) vTaskDelay( 1 );   /* the FIR's second run, which is the one the dsp task preempts */
  uint32_t fir_now = fir_runs;
  logf( "~[dsp] noise task ran %u times", dsp_runs, 0, 0 );
  logf( "~[mem] heap: at least %u bytes free; ctl stack: %u words never used", xPortGetMinimumEverFreeHeapSize(), uxTaskGetStackHighWaterMark( NULL ), 0 );
  logf( "[dsp] noise task: %u bad results; fir: %u mismatches", dsp_bad, fir_bad, 0 );

  int ok = ( dsp_bad == 0 ) && ( fir_bad == 0 ) && ( fir_now >= 2 ) && ( tmr_now >= 9 ) && ( brv_rx_dropped == 0 ) && ( rx_count == 4 )
           && ( memcmp( rx_text, RX_EXPECT, 4 ) == 0 ) && ( ctx_med > 0 );
  logf( ok ? "[ctl] PASS" : "[ctl] FAIL", 0, 0, 0 );
  while( uxQueueMessagesWaiting( log_q ) ) vTaskDelay( 1 );
  vTaskDelay( 2 );
  if( ok ) brv_pass();
  brv_fail( 2 );
}

int main( void )
{
  UART_CLKDIV = DEMO_UART_CLKDIV;
  uart_puts( "BRV32P FreeRTOS V11.3.3 demo\n" );

  /* test data: a fixed pseudo-random sequence, small enough that no sum saturates oddly */
  uint32_t s = 12345;
  for( int i = 0; i < FIR_OUTS + FIR_TAPS; i++ ) { s = s * 1103515245u + 12345u; fir_x[i] = ( int16_t ) ( ( int32_t ) ( s >> 16 ) % 8192 ); }
  for( int k = 0; k < FIR_TAPS; k++ )            { s = s * 1103515245u + 12345u; fir_h[k] = ( int16_t ) ( ( int32_t ) ( s >> 16 ) % 1024 ); }
  fir_ref_calc();

  log_q = xQueueCreate( 24, sizeof( log_t ) );
  brv_rx_queue = xQueueCreate( 8, sizeof( brv_rx_item_t ) );
  configASSERT( log_q && brv_rx_queue );
  xTaskCreate( console_task, "cons", 128, NULL, 1, NULL );
  xTaskCreate( ctl_task, "ctl", 160, NULL, 4, NULL );
  vTaskStartScheduler();
  brv_fail( 3 );
}
