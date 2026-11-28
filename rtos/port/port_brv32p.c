/*
 * port_brv32p.c — the BRV32P parts of the FreeRTOS port: the tick from the SoC timer, and the interrupt
 * handler the port calls for every interrupt (portasmHAS_MTIME is 0).
 *
 * Timer (rtl/periph/timer.v, 0x2000_0200): CTRL, PRESCALER, COMPARE, COUNT, STATUS. With prescaler 0 and
 * auto-reload, the match flag is set every COMPARE + 1 cycles and stays set until a 1 is written to STATUS;
 * its level is mip.MTIP. The handler clears it first thing (and reads STATUS back, so the write has reached
 * the timer before MRET), then runs the kernel's tick.
 *
 * UART receive (0x2000_0100): irq = rx_valid, a level in mip.MEIP (mcause 11), cleared by reading RXDATA.
 * The handler reads it and sends the byte to a queue, which wakes the receiving task.
 *
 * No nesting: the trap clears mstatus.MIE, and the port never sets it again before MRET, so one interrupt
 * runs to completion on the one ISR stack. doc/rtos.md section "Interrupts".
 */
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"
#include "brv32p_rtos.h"

#define TIMER_BASE   0x20000200UL
#define UART_BASE    0x20000100UL
#define TIMER_CTRL   (*(volatile uint32_t *)(TIMER_BASE + 0x00))
#define TIMER_PRESC  (*(volatile uint32_t *)(TIMER_BASE + 0x04))
#define TIMER_CMP    (*(volatile uint32_t *)(TIMER_BASE + 0x08))
#define TIMER_COUNT  (*(volatile uint32_t *)(TIMER_BASE + 0x0C))
#define TIMER_STATUS (*(volatile uint32_t *)(TIMER_BASE + 0x10))
#define UART_RXDATA  (*(volatile uint32_t *)(UART_BASE + 0x04))
#define UART_STATUS  (*(volatile uint32_t *)(UART_BASE + 0x08))

#define MIE_MTIE (1u << 7)
#define MIE_MEIE (1u << 11)

QueueHandle_t brv_rx_queue;            /* set by the application before the scheduler starts */
volatile uint32_t brv_tick_first, brv_tick_last, brv_tick_n;
volatile uint32_t brv_isr_nosw_sum, brv_isr_nosw_n, brv_isr_sw_sum, brv_isr_sw_n;
volatile uint32_t brv_rx_dropped;

static inline uint32_t mcycle(void)
{
  uint32_t c;
  __asm__ volatile ("csrr %0, mcycle" : "=r" (c));
  return c;
}

/* Called by xPortStartScheduler, before the first task starts. */
void vPortSetupTimerInterrupt( void )
{
  TIMER_CTRL  = 0;
  TIMER_PRESC = 0;
  TIMER_CMP   = ( configCPU_CLOCK_HZ / configTICK_RATE_HZ ) - 1;   /* a match every COMPARE + 1 cycles */
  TIMER_COUNT = 0;
  TIMER_STATUS = 1;                       /* clear a stale flag */
  TIMER_CTRL  = 3;                        /* enable + auto-reload */
  __asm__ volatile ( "csrs mie, %0" :: "r" ( MIE_MTIE | MIE_MEIE ) );   /* interrupts reach the core once the first task enables MIE */
}

void freertos_risc_v_application_interrupt_handler( void )
{
  uint32_t t0 = mcycle();
  uint32_t cause;
  __asm__ volatile ( "csrr %0, mcause" : "=r" ( cause ) );

  if( cause == 0x80000007u )              /* machine timer: the tick */
  {
    TIMER_STATUS = 1;
    ( void ) TIMER_STATUS;
    if( brv_tick_n == 0 ) brv_tick_first = t0;
    brv_tick_last = t0;
    brv_tick_n++;
    if( xTaskIncrementTick() != pdFALSE )
    {
      vTaskSwitchContext();
      brv_isr_sw_sum += mcycle() - t0; brv_isr_sw_n++;
    }
    else
    {
      brv_isr_nosw_sum += mcycle() - t0; brv_isr_nosw_n++;
    }
  }
  else if( cause == 0x8000000Bu )         /* external: the UART received a byte */
  {
    uint32_t st = UART_STATUS;
    if( ( st & 2u ) != 0 )                /* rx_valid */
    {
      brv_rx_item_t it;
      it.byte = UART_RXDATA & 0xFFu;      /* the read clears rx_valid and the interrupt */
      it.stamp = t0;
      BaseType_t woken = pdFALSE;
      if( brv_rx_queue == NULL || xQueueSendFromISR( brv_rx_queue, &it, &woken ) != pdPASS )
        brv_rx_dropped++;
      if( woken != pdFALSE )
        vTaskSwitchContext();
    }
  }
  else
  {
    brv_fail( 1338 );
  }
}

/* Any exception other than ECALL (the yield) is a bug: report it through tohost. */
void freertos_risc_v_application_exception_handler( void )
{
  brv_fail( 1337 );
}

void brv_assert_failed( void )
{
  brv_fail( 1339 );
}
