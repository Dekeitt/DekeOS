/* Contador físico serializado: benchmark o plazo de transporte de bloque. */
.section .text.bench_counter, "ax", %progbits
.balign 4
.global nano_timer_counter
.type nano_timer_counter, %function
nano_timer_counter:
    isb
    mrs x0, cntpct_el0
    isb
    ret

