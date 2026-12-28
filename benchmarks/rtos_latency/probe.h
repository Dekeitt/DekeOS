/* Identical semaphore handoff and timer-to-thread measurement logic.
   Adapter must provide counter(), frequency(), str(), num(), put(), and
   the nb_* synchronization primitives. Single CPU only. */
#ifndef NB_LATENCY_PROBE_H
#define NB_LATENCY_PROBE_H
#define NB_RTT_COUNT 129u
#define NB_IRQ_COUNT 21u
static volatile unsigned nb_armed,nb_irq_count,nb_peer_count;
static volatile uint64_t nb_background_laps;
#ifdef NB_RTOS_STRESS
static void nb_background(void) {
    for (;;) {
        NB_CHECK(work(1)==UINT64_C(8189327137530073953));
        nb_background_laps++;
    }
}
#endif
static volatile uint64_t nb_irq_stamp[NB_IRQ_COUNT];
static uint64_t nb_rtt[NB_RTT_COUNT],nb_wake[NB_IRQ_COUNT];
static void nb_give_request(void);
static void nb_take_request(void);
static void nb_give_reply(void);
static void nb_take_reply(void);
static void nb_signal_irq(void);
static void nb_wait_irq(void);
static void nb_start_periodic(void);
static void nb_irq_event(void) {
    unsigned i=nb_irq_count;
    if(nb_armed && i<NB_IRQ_COUNT) {
        nb_irq_stamp[i]=counter();
        nb_irq_count=i+1;
        nb_signal_irq();
    }
}
static void nb_peer(void) {
    for(;;) {
        nb_take_request();
        nb_peer_count++;
        nb_give_reply();
    }
}
static void nb_latency(void) {
    for(unsigned i=0;i<NB_RTT_COUNT;i++) {
        const uint64_t a=counter();
        nb_give_request();
        nb_take_reply();
        nb_rtt[i]=counter()-a;
        NB_CHECK(nb_peer_count==i+1 && nb_rtt[i]>0);
    }
    nb_armed=1;
    nb_start_periodic();
    for(unsigned i=0;i<NB_IRQ_COUNT;i++) {
        nb_wait_irq();
        const uint64_t end=counter(),begin=nb_irq_stamp[i];
        NB_CHECK(nb_irq_count==i+1 && end>=begin && begin>0);
        nb_wake[i]=end-begin;
    }
    nb_armed=0;
    str("NB LAT FREQ ");num(frequency());put('\n');
    for(unsigned i=0;i<NB_RTT_COUNT;i++) {
        str("NB LAT RTT ");num(i);put(' ');num(nb_rtt[i]);put('\n');
    }
    for(unsigned i=0;i<NB_IRQ_COUNT;i++) {
        str("NB LAT IRQ ");num(i);put(' ');num(nb_irq_stamp[i]);put(' ');num(nb_wake[i]);put('\n');
    }
    str("NB LAT LOAD ");num(nb_background_laps);put('\n');
    str("NB LAT DONE ");num(nb_peer_count);put('\n');
}
#endif
