/*
 * FreeRTOSConfig.h — FreeRTOS-Kernel V11.3.3 on BRV32P (rtos/, doc/rtos.md).
 *
 * The BRV32P timer is not a CLINT, so configMTIME_BASE_ADDRESS and
 * configMTIMECMP_BASE_ADDRESS are 0 and rtos/port/port_brv32p.c supplies the tick
 * (vPortSetupTimerInterrupt and the application interrupt handler).
 */
#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H

#ifndef __ASSEMBLER__
#include <stdint.h>
extern void brv_assert_failed(void);
#endif

/* The context switch saves the DSP state (accumulator, address generators, hardware loop). 0 = do not. */
#ifndef configBRV32P_SAVE_DSP
  #define configBRV32P_SAVE_DSP            1
#endif

#define configMTIME_BASE_ADDRESS           ( 0 )
#define configMTIMECMP_BASE_ADDRESS        ( 0 )

#define configCPU_CLOCK_HZ                 ( 100000000UL )
/* 10 kHz: a 100 us tick, so that a simulation of tens of ticks is a few hundred thousand cycles */
#define configTICK_RATE_HZ                 ( 10000 )
#define configUSE_PREEMPTION               1
#define configUSE_TIME_SLICING             1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION 0
#define configMAX_PRIORITIES               8
#define configMINIMAL_STACK_SIZE           ( 64 )
#define configMAX_TASK_NAME_LEN            6
#define configUSE_16_BIT_TICKS             0
#define configIDLE_SHOULD_YIELD            1
#define configUSE_MUTEXES                  0
#define configUSE_RECURSIVE_MUTEXES        0
#define configUSE_COUNTING_SEMAPHORES      0
#define configQUEUE_REGISTRY_SIZE          0
#define configUSE_QUEUE_SETS               0
#define configUSE_TASK_NOTIFICATIONS       1
#define configTASK_NOTIFICATION_ARRAY_ENTRIES 1
#define configUSE_TRACE_FACILITY           0
#define configUSE_IDLE_HOOK                0
#define configUSE_TICK_HOOK                0
#define configUSE_MALLOC_FAILED_HOOK       0
#define configCHECK_FOR_STACK_OVERFLOW     0
#define configUSE_NEWLIB_REENTRANT         0
#define configENABLE_BACKWARD_COMPATIBILITY 0
#define configSUPPORT_DYNAMIC_ALLOCATION   1
#define configSUPPORT_STATIC_ALLOCATION    0
#define configTOTAL_HEAP_SIZE              ( 8192 )
#define configAPPLICATION_ALLOCATED_HEAP   0
#define configISR_STACK_SIZE_WORDS         ( 128 )

#define configUSE_TIMERS                   1
#define configTIMER_TASK_PRIORITY          ( 6 )
#define configTIMER_QUEUE_LENGTH           4
#define configTIMER_TASK_STACK_DEPTH       ( 96 )

#define configASSERT( x )                  do { if( ( x ) == 0 ) { brv_assert_failed(); } } while( 0 )

#define INCLUDE_vTaskDelay                 1
#define INCLUDE_vTaskDelayUntil            1
#define INCLUDE_vTaskPrioritySet           1
#define INCLUDE_vTaskDelete                1
#define INCLUDE_uxTaskGetStackHighWaterMark 1
#define INCLUDE_xTaskGetCurrentTaskHandle  1

#endif /* FREERTOS_CONFIG_H */
