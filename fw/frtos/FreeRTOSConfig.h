/*
 * FreeRTOSConfig.h for the serial-test SoC (CVA5 RV32IM, M-mode, CLINT @0x6002_0000).
 * Heap and task stacks live in DDR (0x4000_0000, behind the 2x serial link pair).
 */
#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H

/* CLINT (serial-test custom map) */
#define configMTIME_BASE_ADDRESS        0x60020000UL
#define configMTIMECMP_BASE_ADDRESS     0x60020008UL

/* Clocks */
#define configSYSTICK_CLOCK_HZ          50000000UL   /* mtime runs at sys clk */
#define configCPU_CLOCK_HZ              50000000UL   /* mtime runs at sys clk */
#define configTICK_RATE_HZ              1000U

/* Scheduler */
#define configUSE_PREEMPTION            1
#define configUSE_TIME_SLICING          1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION 0
#define configMAX_PRIORITIES            4
#define configMINIMAL_STACK_SIZE        ((uint16_t) 256)   /* words */
#define configISR_STACK_SIZE_WORDS      512
#define configTOTAL_HEAP_SIZE           (64 * 1024)
#define configAPPLICATION_ALLOCATED_HEAP 1   /* ucHeap provided by app, placed in DDR */
#define configMAX_TASK_NAME_LEN         12
#define configUSE_16_BIT_TICKS          0
#define configIDLE_SHOULD_YIELD         1
#define configUSE_TASK_NOTIFICATIONS    1
#define configTASK_NOTIFICATION_ARRAY_ENTRIES 1
#define configUSE_MUTEXES               1
#define configUSE_RECURSIVE_MUTEXES     0
#define configUSE_COUNTING_SEMAPHORES   0
#define configUSE_QUEUE_SETS            0
#define configUSE_TICKLESS_IDLE         0
#define configUSE_MALLOC_FAILED_HOOK    1
#define configCHECK_FOR_STACK_OVERFLOW  2
#define configUSE_IDLE_HOOK             0
#define configUSE_TICK_HOOK             0

/* Interrupt behaviour (CLINT machine-timer only + UART rx) */
#define configKERNEL_INTERRUPT_PRIORITY         0
#define configMAX_SYSCALL_INTERRUPT_PRIORITY    0
#define configPRIO_BITS                         3
#define configASSERT(x)   if ((x) == 0) vAssertCalled(__FILE__, __LINE__)

/* Software timers off, co-routines off */
#define configUSE_TIMERS        0
#define configUSE_CO_ROUTINES   0
#define configMAX_CO_ROUTINE_PRIORITIES 0

/* Include support */
#define INCLUDE_vTaskPrioritySet        0
#define INCLUDE_uxTaskPriorityGet       0
#define INCLUDE_vTaskDelete             0
#define INCLUDE_vTaskSuspend            0
#define INCLUDE_vTaskDelayUntil         1
#define INCLUDE_vTaskDelay              1
#define INCLUDE_xTaskGetSchedulerState  0
#define INCLUDE_xTaskGetCurrentTaskHandle 0
#define INCLUDE_uxTaskGetStackHighWaterMark 0
#define INCLUDE_xTaskGetIdleTaskHandle  0
#define INCLUDE_eTaskGetState           0
#define INCLUDE_xTaskAbortDelay         0
#define INCLUDE_xTaskGetHandle          0
#define INCLUDE_xTaskResumeFromISR      0
#define INCLUDE_xTimerPendFunctionCall  0

/* Trace */
#define configUSE_TRACE_FACILITY        0
#define configUSE_STATS_FORMATTING_FUNCTIONS 0
#define configGENERATE_RUN_TIME_STATS   0
#define configRECORD_STACK_HIGH_ADDRESS 1

#endif /* FREERTOS_CONFIG_H */
