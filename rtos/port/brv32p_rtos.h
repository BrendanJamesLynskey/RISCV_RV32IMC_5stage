/* brv32p_rtos.h — what the port and the demo share. */
#ifndef BRV32P_RTOS_H
#define BRV32P_RTOS_H
#include <stdint.h>
#include "FreeRTOS.h"
#include "queue.h"

typedef struct { uint32_t byte; uint32_t stamp; } brv_rx_item_t;   /* stamp: mcycle at the interrupt's entry */

extern QueueHandle_t brv_rx_queue;
extern volatile uint32_t brv_tick_first, brv_tick_last, brv_tick_n;
extern volatile uint32_t brv_isr_nosw_sum, brv_isr_nosw_n, brv_isr_sw_sum, brv_isr_sw_n;
extern volatile uint32_t brv_rx_dropped;

/* Ends the run through tohost: 1 = pass, (n << 1) | 1 = fail case n (as the ISA tests). Never returns. */
void brv_fail( uint32_t n ) __attribute__( ( noreturn ) );
void brv_pass( void ) __attribute__( ( noreturn ) );
#endif
