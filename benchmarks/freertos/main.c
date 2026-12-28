/* Original QEMU virt board support and shared NanoBench workload. */
#include <stdint.h>
#include <stddef.h>
#include "FreeRTOS.h"
#include "task.h"
#ifdef NB_RTOS_LATENCY
#include "semphr.h"
#endif

#define REG32(a) (*(volatile uint32_t *)(uintptr_t)(a))
#define REG8(a) (*(volatile uint8_t *)(uintptr_t)(a))
#define GD 0x08000000UL
#define GC 0x08010000UL
static volatile uint64_t peer_runs;
static uint64_t period;
static StaticTask_t bench_tcb,peer_tcb;
static StackType_t bench_stack[512],peer_stack[512];
extern uint64_t work(uint64_t);

static void put(char c) {
    while (REG32(0x09000018UL)&(1u<<5)) {}
    REG32(0x09000000UL)=(uint32_t)c;
}
static void str(const char *s) { while(*s) put(*s++); }
static void num(uint64_t n) {
    char b[24]; unsigned i=0;
    do { b[i++]=(char)('0'+n%10); n/=10; } while(n);
    while(i) put(b[--i]);
}
static uint64_t frequency(void) { uint64_t v; __asm__ volatile("mrs %0,cntfrq_el0":"=r"(v)); return v; }
static uint64_t counter(void) { uint64_t v; __asm__ volatile("isb; mrs %0,cntpct_el0":"=r"(v)::"memory"); return v; }
void nb_assert(unsigned line) {
    __asm__ volatile("msr daifset,#0xf":::"memory");
    str("NB RTOS FAIL ");num(line);put('\n');
    for (;;) __asm__ volatile("wfi");
}
#ifdef NB_RTOS_LATENCY
#define NB_CHECK(c) configASSERT(c)
void nb_assert_at(const char *file,unsigned line) {
    __asm__ volatile("msr daifset,#0xf":::"memory");
    str("NB RTOS FAIL ");str(file);put(' ');num(line);put('\n');
    for (;;) __asm__ volatile("wfi");
}
#include "../rtos_latency/probe.h"
static StaticSemaphore_t req_buf,reply_buf,irq_buf;
#ifdef NB_RTOS_STRESS
static StaticTask_t load_tcb;
static StackType_t load_stack[512];
static void load(void *arg) { (void)arg; nb_background(); }
#endif
static SemaphoreHandle_t req,reply,irq_sem;
static void nb_give_request(void) { configASSERT(xSemaphoreGive(req)==pdTRUE); }
static void nb_take_request(void) { configASSERT(xSemaphoreTake(req,portMAX_DELAY)==pdTRUE); }
static void nb_give_reply(void) { configASSERT(xSemaphoreGive(reply)==pdTRUE); }
static void nb_take_reply(void) { configASSERT(xSemaphoreTake(reply,portMAX_DELAY)==pdTRUE); }
static void nb_signal_irq(void) {
    BaseType_t woken=pdFALSE;
    configASSERT(xSemaphoreGiveFromISR(irq_sem,&woken)==pdTRUE);
    portYIELD_FROM_ISR(woken);
}
static void nb_wait_irq(void) { configASSERT(xSemaphoreTake(irq_sem,portMAX_DELAY)==pdTRUE); }
static void nb_start_periodic(void) {}
#endif
void nb_tick_clear(void) {
    __asm__ volatile("msr cntp_tval_el0,%0; isb"::"r"(period):"memory");
}
void nb_tick_setup(void) {
    period=frequency()/configTICK_RATE_HZ;
    configASSERT(period>0 && period<=0x7fffffff);
    nb_tick_clear();
    __asm__ volatile("msr cntp_ctl_el0,%0; isb"::"r"(1UL):"memory");
}
void vApplicationIRQHandler(uint32_t token) {
    unsigned id=token&0x3ff;
    if(id==30) {
#ifdef NB_RTOS_LATENCY
        nb_irq_event();
        /* The port's FromISR helper temporarily unmasks CPU IRQs while
           restoring the GIC priority mask. Tick_Handler requires DAIF.I=1
           at entry (port.c:415); restore the exception-entry invariant. */
        __asm__ volatile("msr daifset,#2; isb":::"memory");
#endif
        FreeRTOS_Tick_Handler();
    }
    else if(id<1020) nb_assert(998);
}
static void gic_init(void) {
    REG32(GD)=0;REG32(GC)=0;
    unsigned banks=(REG32(GD+4)&31)+1;
    for(unsigned i=0;i<banks;i++) {
        REG32(GD+0x180+4*i)=0xffffffffu;
        REG32(GD+0x280+4*i)=0xffffffffu;
    }
    REG32(GD+0x80)=0;
    REG32(GD+0xc04)&=~(1u<<29);
    REG8(GD+0x400+30)=0xe0;
    REG32(GC+4)=0xff;REG32(GC+8)=0;
    REG32(GD+0x100)=1u<<30;
    REG32(GD)=1;REG32(GC)=1;
    __asm__ volatile("dsb sy; isb":::"memory");
}
static void peer(void *unused) {
    (void)unused;
    #ifdef NB_RTOS_LATENCY
    nb_peer();
    #else
    for (;;) {peer_runs++;vTaskDelay(1);}
    #endif
}
static void benchmark(void *unused) {
    (void)unused;
#ifdef NB_RTOS_LATENCY
    nb_latency();
#else
    TickType_t before=xTaskGetTickCount();
    vTaskDelay(2);
    TickType_t ticks=xTaskGetTickCount()-before;
    uint64_t el,sctlr;
    __asm__ volatile("mrs %0,CurrentEL":"=r"(el));
    __asm__ volatile("mrs %0,sctlr_el1":"=r"(sctlr));
    configASSERT(ticks>=2 && peer_runs>0 && el==4 && !(sctlr&0x1005));
    str("NB RTOS READY ");num(ticks);put(' ');num(peer_runs);put(' ');num(el);put(' ');num(sctlr);put('\n');
    str("NB FREQ ");num(frequency());put('\n');
    for(unsigned i=0;i<11;i++) {
        uint64_t a=counter(), result=work(1), b=counter();
        str("NB SAMPLE ");num(b-a);put(' ');num(result);put('\n');
    }
    str("NB DONE\n");
#endif
    for (;;) vTaskDelay(1);
}
void nb_main(void) {
    uint64_t el;__asm__ volatile("mrs %0,CurrentEL":"=r"(el));configASSERT(el==4);
    gic_init();
#ifdef NB_RTOS_LATENCY
    req=xSemaphoreCreateBinaryStatic(&req_buf);reply=xSemaphoreCreateBinaryStatic(&reply_buf);irq_sem=xSemaphoreCreateBinaryStatic(&irq_buf);
    configASSERT(req && reply && irq_sem);
#endif
    #ifdef NB_RTOS_LATENCY
    #ifdef NB_RTOS_STRESS
    configASSERT(xTaskCreateStatic(load,"load",512,0,1,load_stack,&load_tcb)!=0);
    #endif
    configASSERT(xTaskCreateStatic(peer,"peer",512,0,2,peer_stack,&peer_tcb)!=0);
    configASSERT(xTaskCreateStatic(benchmark,"bench",512,0,3,bench_stack,&bench_tcb)!=0);
    #else
    configASSERT(xTaskCreateStatic(peer,"peer",512,0,1,peer_stack,&peer_tcb)!=0);
    configASSERT(xTaskCreateStatic(benchmark,"bench",512,0,2,bench_stack,&bench_tcb)!=0);
    #endif
    vTaskStartScheduler();
    nb_assert(997);
}
/* Minimal freestanding runtime; compiler uses -fno-builtin. */
void *memset(void *dst,int c,size_t n) { unsigned char *p=dst;while(n--) *p++=(unsigned char)c;return dst; }
void *memcpy(void *dst,const void *src,size_t n) { unsigned char *p=dst;const unsigned char *q=src;while(n--) *p++=*q++;return dst; }
int memcmp(const void *a,const void *b,size_t n) { const unsigned char *p=a,*q=b;while(n--){if(*p!=*q)return (int)*p-(int)*q;p++;q++;}return 0; }
size_t strlen(const char *s) { size_t n=0;while(s[n])n++;return n; }
