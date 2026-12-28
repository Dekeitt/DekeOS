/* NanoBench QEMU virt board support for the upstream ThreadX AArch64 GNU port. */
#include <stdint.h>
#include <stddef.h>
#include "tx_api.h"
extern void _tx_timer_interrupt(void);
/* The upstream low-level init dereferences this pointer. No dynamic allocation. */
extern char __stack_top[];
void *__top_of_ram = __stack_top;

#define REG32(a) (*(volatile uint32_t *)(uintptr_t)(a))
#define REG8(a) (*(volatile uint8_t *)(uintptr_t)(a))
#define GD 0x08000000UL
#define GC 0x08010000UL
static volatile uint64_t peer_runs;
static uint64_t period;
static TX_THREAD bench_tcb,peer_tcb;
static _Alignas(16) unsigned char bench_stack[4096],peer_stack[4096];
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
#define NB_ASSERT(c) do { if (!(c)) nb_assert(__LINE__); } while (0)
#ifdef NB_RTOS_LATENCY
#define NB_CHECK(c) NB_ASSERT(c)
#include "../rtos_latency/probe.h"
static TX_SEMAPHORE req,reply,irq_sem;
#ifdef NB_RTOS_STRESS
static TX_THREAD load_tcb;
static _Alignas(16) unsigned char load_stack[4096];
static void load(ULONG arg) { (void)arg; nb_background(); }
#endif
static void nb_give_request(void) { NB_ASSERT(tx_semaphore_put(&req)==TX_SUCCESS); }
static void nb_take_request(void) { NB_ASSERT(tx_semaphore_get(&req,TX_WAIT_FOREVER)==TX_SUCCESS); }
static void nb_give_reply(void) { NB_ASSERT(tx_semaphore_put(&reply)==TX_SUCCESS); }
static void nb_take_reply(void) { NB_ASSERT(tx_semaphore_get(&reply,TX_WAIT_FOREVER)==TX_SUCCESS); }
static void nb_signal_irq(void) { NB_ASSERT(tx_semaphore_ceiling_put(&irq_sem,1)==TX_SUCCESS); }
static void nb_wait_irq(void) { NB_ASSERT(tx_semaphore_get(&irq_sem,TX_WAIT_FOREVER)==TX_SUCCESS); }
static void nb_start_periodic(void) {}
#endif
static void nb_tick_clear(void) {
    __asm__ volatile("msr cntp_tval_el0,%0; isb"::"r"(period):"memory");
}
static void nb_tick_setup(void) {
    period=frequency()/TX_TIMER_TICKS_PER_SECOND;
    NB_ASSERT(period>0 && period<=0x7fffffff);
    nb_tick_clear();
    __asm__ volatile("msr cntp_ctl_el0,%0; isb"::"r"(1UL):"memory");
}
void nb_irq(void) {
    uint32_t token=REG32(GC+0x0c);
    unsigned id=token&0x3ff;
    if(id==30) {
#ifdef NB_RTOS_LATENCY
        nb_irq_event();
#endif
        nb_tick_clear(); _tx_timer_interrupt();
    }
    else if(id<1020) nb_assert(998);
    if(id<1020) REG32(GC+0x10)=token;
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
static void peer(ULONG unused) {
    (void)unused;
#ifdef NB_RTOS_LATENCY
    nb_peer();
#else
    for (;;) {peer_runs++;NB_ASSERT(tx_thread_sleep(1)==TX_SUCCESS);}
#endif
}
static void benchmark(ULONG unused) {
    (void)unused;
#ifdef NB_RTOS_LATENCY
    nb_latency();
#else
    ULONG before=tx_time_get();
    NB_ASSERT(tx_thread_sleep(2)==TX_SUCCESS);
    ULONG ticks=tx_time_get()-before;
    uint64_t el,sctlr;
    __asm__ volatile("mrs %0,CurrentEL":"=r"(el));
    __asm__ volatile("mrs %0,sctlr_el1":"=r"(sctlr));
    NB_ASSERT(ticks>=2 && peer_runs>0 && el==4 && !(sctlr&0x1005));
    str("NB RTOS READY ");num(ticks);put(' ');num(peer_runs);put(' ');num(el);put(' ');num(sctlr);put('\n');
    str("NB FREQ ");num(frequency());put('\n');
    for(unsigned i=0;i<11;i++) {
        uint64_t a=counter(), result=work(1), b=counter();
        str("NB SAMPLE ");num(b-a);put(' ');num(result);put('\n');
    }
    str("NB DONE\n");
#endif
    for (;;) NB_ASSERT(tx_thread_sleep(1)==TX_SUCCESS);
}
void tx_application_define(void *unused) {
    (void)unused;
#ifdef NB_RTOS_LATENCY
    NB_ASSERT(tx_semaphore_create(&req,"req",0)==TX_SUCCESS);
    NB_ASSERT(tx_semaphore_create(&reply,"reply",0)==TX_SUCCESS);
    NB_ASSERT(tx_semaphore_create(&irq_sem,"irq",0)==TX_SUCCESS);
#ifdef NB_RTOS_STRESS
    NB_ASSERT(tx_thread_create(&load_tcb,"load",load,0,load_stack,sizeof load_stack,3,3,TX_NO_TIME_SLICE,TX_AUTO_START)==TX_SUCCESS);
#endif
#endif
    NB_ASSERT(tx_thread_create(&peer_tcb,"peer",peer,0,peer_stack,sizeof peer_stack,2,2,TX_NO_TIME_SLICE,TX_AUTO_START)==TX_SUCCESS);
    NB_ASSERT(tx_thread_create(&bench_tcb,"bench",benchmark,0,bench_stack,sizeof bench_stack,1,1,TX_NO_TIME_SLICE,TX_AUTO_START)==TX_SUCCESS);
    nb_tick_setup(); /* IRQ remains masked until the ThreadX scheduler starts. */
}
void nb_main(void) {
    uint64_t el;__asm__ volatile("mrs %0,CurrentEL":"=r"(el));NB_ASSERT(el==4);
    gic_init();
    tx_kernel_enter();
    nb_assert(997);
}
/* Minimal freestanding runtime; compiler uses -fno-builtin. */
void *memset(void *dst,int c,size_t n) { unsigned char *p=dst;while(n--) *p++=(unsigned char)c;return dst; }
void *memcpy(void *dst,const void *src,size_t n) { unsigned char *p=dst;const unsigned char *q=src;while(n--) *p++=*q++;return dst; }
int memcmp(const void *a,const void *b,size_t n) { const unsigned char *p=a,*q=b;while(n--){if(*p!=*q)return (int)*p-(int)*q;p++;q++;}return 0; }
size_t strlen(const char *s) { size_t n=0;while(s[n])n++;return n; }
