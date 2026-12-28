/* NanoBench experimental Cortex-A53 GICv2 board configuration. */
#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H
#include <stdint.h>
void nb_assert(unsigned line);
#ifdef NB_RTOS_LATENCY
void nb_assert_at(const char *file,unsigned line);
#endif
void nb_tick_setup(void);
void nb_tick_clear(void);
#ifdef NB_RTOS_LATENCY
#define configASSERT(x) do { if (!(x)) nb_assert_at(__FILE__,__LINE__); } while (0)
#else
#define configASSERT(x) do { if (!(x)) nb_assert(__LINE__); } while (0)
#endif
#define configUSE_PREEMPTION 1
#define configUSE_TIME_SLICING 1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION 0
#define configTICK_RATE_HZ 10
#define configTICK_TYPE_WIDTH_IN_BITS TICK_TYPE_WIDTH_64_BITS
#define configMAX_PRIORITIES 4
#define configMINIMAL_STACK_SIZE 256
#define configMAX_TASK_NAME_LEN 12
#define configUSE_IDLE_HOOK 0
#define configUSE_TICK_HOOK 0
#define configUSE_TIMERS 0
/* V11.1.0 compiles its static timer-memory callback even with timers off. */
#define configTIMER_TASK_STACK_DEPTH 256
#define configSUPPORT_STATIC_ALLOCATION 1
#define configSUPPORT_DYNAMIC_ALLOCATION 0
#define configKERNEL_PROVIDED_STATIC_MEMORY 1
#define configCHECK_FOR_STACK_OVERFLOW 0
#define configUSE_MUTEXES 0
#define configUSE_COUNTING_SEMAPHORES 0
#define configUSE_RECURSIVE_MUTEXES 0
#define INCLUDE_vTaskDelay 1
#define configINTERRUPT_CONTROLLER_BASE_ADDRESS 0x08000000UL
#define configINTERRUPT_CONTROLLER_CPU_INTERFACE_OFFSET 0x10000UL
#define configUNIQUE_INTERRUPT_PRIORITIES 16
#define configMAX_API_CALL_INTERRUPT_PRIORITY 10
#define configSETUP_TICK_INTERRUPT() nb_tick_setup()
#define configCLEAR_TICK_INTERRUPT() nb_tick_clear()
#endif
