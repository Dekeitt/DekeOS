typedef unsigned long long u64;
typedef unsigned int u32;
static volatile u32 *const uart=(volatile u32 *)0x09000000;
static void put(char c) { while(uart[6] & (1u<<5)) {} uart[0]=(u32)c; }
static void str(const char *s) { while(*s) put(*s++); }
static void num(u64 n) { char b[24]; unsigned i=0; do { b[i++]=(char)('0'+n%10); n/=10; } while(n); while(i) put(b[--i]); }
static u64 counter(void) { u64 x; __asm__ volatile("isb; mrs %0, cntpct_el0":"=r"(x)::"memory"); return x; }
__attribute__((noinline)) static u64 work(u64 x) {
 for(unsigned i=0;i<100000;i++) { x=x*6364136223846793005ULL+1; __asm__ volatile("" : "+r"(x)); }
 return x;
}
void bench_main(void) {
 u64 freq; __asm__ volatile("mrs %0, cntfrq_el0":"=r"(freq));
 str("NB FREQ "); num(freq); put('\n');
 for(unsigned i=0;i<11;i++) {
   u64 a=counter(), result=work(1), b=counter();
   str("NB SAMPLE "); num(b-a); put(' '); num(result); put('\n');
 }
 str("NB DONE\n");
}
