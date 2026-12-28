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


/* Comparador absoluto, sección separada para eliminarlo de perfiles
 * que no utilizan el plazo de I/O. */
.section .text.io_deadline, "ax", %progbits
.balign 4
.global nano_timer_program_absolute
.type nano_timer_program_absolute, %function
nano_timer_program_absolute:
    msr cntp_cval_el0, x0
    mov x1, #1
    msr cntp_ctl_el0, x1
    isb
    ret
