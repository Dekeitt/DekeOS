typedef unsigned long long u64;
typedef unsigned int u32;
static volatile u32 *const uart=(volatile u32 *)0x09000000;
static void put(char c) { while(uart[6] & (1u<<5)) {} uart[0]=(u32)c; }
static void str(const char *s) { while(*s) put(*s++); }
static void num(u64 n) { char b[24]; unsigned i=0; do { b[i++]=(char)('0'+n%10); n/=10; } while(n); while(i) put(b[--i]); }
static u64 counter(void) { u64 x; __asm__ volatile("isb; mrs %0, cntpct_el0":"=r"(x)::"memory"); return x; }
extern u64 work(u64 x);
void bench_main(void) {
#ifdef NB_MMU
 u64 sctlr, tcr, mair, daif, el;
 __asm__ volatile("mrs %0, sctlr_el1":"=r"(sctlr));
 __asm__ volatile("mrs %0, tcr_el1":"=r"(tcr));
 __asm__ volatile("mrs %0, mair_el1":"=r"(mair));
 __asm__ volatile("mrs %0, daif":"=r"(daif));
 __asm__ volatile("mrs %0, CurrentEL":"=r"(el));
 str("NB STATE "); num(sctlr); put(' '); num(tcr); put(' '); num(mair); put(' '); num(daif); put(' '); num(el); put('\n');
#endif
 u64 freq; __asm__ volatile("mrs %0, cntfrq_el0":"=r"(freq));
 str("NB FREQ "); num(freq); put('\n');
 for(unsigned i=0;i<11;i++) {
   u64 a=counter(), result=work(1), b=counter();
   str("NB SAMPLE "); num(b-a); put(' '); num(result); put('\n');
 }
 str("NB DONE\n");
}
