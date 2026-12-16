#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H

/* Leg RISC ISA Open Source Project - Embedded3 MCU (6.25 MHz on Mizar Z7) */

#define configUSE_PREEMPTION                     1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION  1      /* CLZ-based ready bitmap */
#define configUSE_TICKLESS_IDLE                  0
#define configCPU_CLOCK_HZ                       ( 6250000UL )
#define configSYSTICK_CLOCK_HZ                   configCPU_CLOCK_HZ
#define configTICK_RATE_HZ                       ( ( TickType_t ) 3125 )   /* 2000 core cycles per tick */
#define configMAX_PRIORITIES                     5
#define configMINIMAL_STACK_SIZE                 ( ( uint16_t ) 128 )
#define configMAX_TASK_NAME_LEN                  8
#define configTICK_TYPE_WIDTH_IN_BITS            TICK_TYPE_WIDTH_32_BITS
#define configIDLE_SHOULD_YIELD                  1
#define configUSE_TIME_SLICING                   1
#define configUSE_TASK_NOTIFICATIONS             1
#define configUSE_MUTEXES                        0
#define configUSE_RECURSIVE_MUTEXES              0
#define configUSE_COUNTING_SEMAPHORES            0
#define configQUEUE_REGISTRY_SIZE                0
#define configUSE_QUEUE_SETS                     0
#define configUSE_NEWLIB_REENTRANT               0
#define configENABLE_BACKWARD_COMPATIBILITY      0

#define configSUPPORT_STATIC_ALLOCATION          0
#define configSUPPORT_DYNAMIC_ALLOCATION         1
#define configTOTAL_HEAP_SIZE                    ( ( size_t ) ( 8 * 1024 ) )

#define configUSE_IDLE_HOOK                      1
#define configUSE_TICK_HOOK                      0
#define configCHECK_FOR_STACK_OVERFLOW           2
#define configUSE_MALLOC_FAILED_HOOK             1
#define configUSE_TIMERS                         0
#define configCHECK_HANDLER_INSTALLATION         1

/* Legv7Embedded / Radix-Embedded3 interrupt priorities: 4 implemented bits (LegVIC reads back 0xF0) */
#define configPRIO_BITS                          4
#define configLIBRARY_LOWEST_INTERRUPT_PRIORITY  15
#define configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY 5
#define configKERNEL_INTERRUPT_PRIORITY          ( configLIBRARY_LOWEST_INTERRUPT_PRIORITY << ( 8 - configPRIO_BITS ) )      /* 0xF0 */
#define configMAX_SYSCALL_INTERRUPT_PRIORITY     ( configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY << ( 8 - configPRIO_BITS ) ) /* 0x50 */

void vAssertCalled( unsigned long ulLine );
#define configASSERT( x )                        if( ( x ) == 0 ) vAssertCalled( __LINE__ )

#define INCLUDE_vTaskDelay                       1
#define INCLUDE_vTaskSuspend                     1
#define INCLUDE_uxTaskGetStackHighWaterMark      1
#define INCLUDE_xTaskGetIdleTaskHandle           1
#define INCLUDE_xTaskGetSchedulerState           1

#endif /* FREERTOS_CONFIG_H */
