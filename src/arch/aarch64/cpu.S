/* Pequeñas operaciones de sistema que Zig no puede expresar de forma portable. */
.section .text.cpu, "ax", %progbits
.balign 4

.global nano_install_vectors
.type nano_install_vectors, %function
nano_install_vectors:
    adrp x0, nano_exception_vectors
    add x0, x0, :lo12:nano_exception_vectors
    msr vbar_el1, x0
    isb
    mrs x0, vbar_el1
    ret

.global nano_mask_all
.type nano_mask_all, %function
nano_mask_all:
    msr daifset, #0xf
    isb
    ret

.global nano_enable_irq
.type nano_enable_irq, %function
nano_enable_irq:
    dsb sy
    isb
    msr daifclr, #2             // Solo IRQ; FIQ, SError y debug siguen enmascarados.
    isb
    ret

.global nano_dsb
.type nano_dsb, %function
nano_dsb:
    dsb sy
    ret

.global nano_wait_irq
.type nano_wait_irq, %function
nano_wait_irq:
    wfi
    ret

.global nano_wait_event
.type nano_wait_event, %function
nano_wait_event:
    wfe
    ret

.global nano_timer_frequency
.type nano_timer_frequency, %function
nano_timer_frequency:
    mrs x0, cntfrq_el0
    ret

.global nano_timer_disable
.type nano_timer_disable, %function
nano_timer_disable:
    msr cntp_ctl_el0, xzr
    isb
    ret

.global nano_timer_program
.type nano_timer_program, %function
nano_timer_program:
    msr cntp_tval_el0, x0      // Intervalo positivo en ticks del contador.
    mov x1, #1                 // ENABLE=1, IMASK=0.
    msr cntp_ctl_el0, x1
    isb
    ret

.global nano_timer_control
.type nano_timer_control, %function
nano_timer_control:
    mrs x0, cntp_ctl_el0
    ret

/* Prueba síncrona: comprobar valores de registros volátiles a través de ERET. */
.global nano_exception_probe
.type nano_exception_probe, %function
nano_exception_probe:
    mov x9, #0x123
    mov x10, #0x456
    movi v0.16b, #0xa5
    movi v31.16b, #0x5a
.global nano_test_brk
nano_test_brk:
    brk #0x4e41
    cmp x9, #0x123
    b.ne 1f
    cmp x10, #0x456
    b.ne 1f
    umov w11, v0.b[0]
    cmp w11, #0xa5
    b.ne 1f
    umov w11, v0.b[15]
    cmp w11, #0xa5
    b.ne 1f
    umov w11, v31.b[0]
    cmp w11, #0x5a
    b.ne 1f
    umov w11, v31.b[15]
    cmp w11, #0x5a
    b.ne 1f
    mov x0, #1
    ret
1:
    mov x0, #0
    ret
