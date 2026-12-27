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
int main(void)
{
    uint64_t freq;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(freq));
    printk("NB FREQ %llu\n", (unsigned long long)freq);
    for (unsigned i=0;i<11;i++) {
        uint64_t a=counter(), result=work(1), b=counter();
        printk("NB SAMPLE %llu %llu\n", (unsigned long long)(b-a), (unsigned long long)result);
    }
    printk("NB DONE\n");
    return 0;
}
