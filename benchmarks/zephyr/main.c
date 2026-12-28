#include <zephyr/kernel.h>
#include <zephyr/sys/printk.h>
#include <stdint.h>
extern uint64_t work(uint64_t);
static uint64_t counter(void)
{
    uint64_t v;
    __asm__ volatile("isb; mrs %0, cntpct_el0" : "=r"(v) :: "memory");
    return v;
}
#ifdef NB_RTOS_LATENCY
static uint64_t frequency(void) { uint64_t v; __asm__ volatile("mrs %0,cntfrq_el0":"=r"(v)); return v; }
static void str(const char *s) { printk("%s",s); }
static void num(uint64_t n) { printk("%llu",(unsigned long long)n); }
static void put(char c) { printk("%c",c); }
static void nb_fail(unsigned line) { printk("NB LAT FAIL %u\n",line); k_panic(); }
#define NB_CHECK(c) do { if(!(c)) nb_fail(__LINE__); } while(0)
#include "../rtos_latency/probe.h"
K_SEM_DEFINE(req,0,1);
K_SEM_DEFINE(reply,0,1);
K_SEM_DEFINE(irq_sem,0,1);
static void nb_give_request(void) { k_sem_give(&req); }
static void nb_take_request(void) { NB_CHECK(k_sem_take(&req,K_FOREVER)==0); }
static void nb_give_reply(void) { k_sem_give(&reply); }
static void nb_take_reply(void) { NB_CHECK(k_sem_take(&reply,K_FOREVER)==0); }
static void nb_signal_irq(void) { NB_CHECK(k_is_in_isr() && k_sem_count_get(&irq_sem)==0); k_sem_give(&irq_sem); }
static void nb_wait_irq(void) { NB_CHECK(k_sem_take(&irq_sem,K_FOREVER)==0); }
static void expiry(struct k_timer *timer) { (void)timer; nb_irq_event(); }
K_TIMER_DEFINE(nb_timer,expiry,NULL);
static void nb_start_periodic(void) { k_timer_start(&nb_timer,K_MSEC(100),K_MSEC(100)); }
static void peer(void *x,void *y,void *z) { (void)x;(void)y;(void)z;nb_peer(); }
K_THREAD_DEFINE(nb_peer_id,4096,peer,NULL,NULL,NULL,1,0,0);
#ifdef NB_RTOS_STRESS
static void load(void *x,void *y,void *z) { (void)x;(void)y;(void)z;nb_background(); }
K_THREAD_DEFINE(nb_load_id,4096,load,NULL,NULL,NULL,2,0,0);
#endif
#endif
int main(void)
{
#ifdef NB_RTOS_LATENCY
    nb_latency();
#else
    uint64_t freq;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(freq));
    printk("NB FREQ %llu\n", (unsigned long long)freq);
    for (unsigned i=0;i<11;i++) {
        uint64_t a=counter(), result=work(1), b=counter();
        printk("NB SAMPLE %llu %llu\n", (unsigned long long)(b-a), (unsigned long long)result);
    }
    printk("NB DONE\n");
#endif
    return 0;
}
