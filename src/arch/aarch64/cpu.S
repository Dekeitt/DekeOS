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

.global nano_timer_counter
.type nano_timer_counter, %function
nano_timer_counter:
    isb
    mrs x0, cntpct_el0
    isb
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

/* MMU de EL1: entrada desde reset de QEMU, cachés y traducción desactivadas.
 * x0=TTBR0, x1=MAIR, x2=TCR. Las tablas y el código están en RAM identidad.
 */
.global nano_mmu_enable
.type nano_mmu_enable, %function
nano_mmu_enable:
    dsb sy
    msr mair_el1, x1
    msr tcr_el1, x2
    msr ttbr0_el1, x0
    msr ttbr1_el1, xzr
    isb
    tlbi vmalle1
    dsb sy
    isb
    ic iallu
    dsb sy
    isb
    mrs x3, sctlr_el1
    orr x3, x3, #1              // M
    orr x3, x3, #4              // C
    orr x3, x3, #0x1000         // I
    orr x3, x3, #0x80000        // WXN
    msr sctlr_el1, x3
    isb
    ret

.global nano_read_sctlr
.type nano_read_sctlr, %function
nano_read_sctlr:
    mrs x0, sctlr_el1
    ret
.global nano_read_tcr
.type nano_read_tcr, %function
nano_read_tcr:
    mrs x0, tcr_el1
    ret
.global nano_read_mair
.type nano_read_mair, %function
nano_read_mair:
    mrs x0, mair_el1
    ret
.global nano_read_ttbr0
.type nano_read_ttbr0, %function
nano_read_ttbr0:
    mrs x0, ttbr0_el1
    ret
.global nano_read_mmfr0
.type nano_read_mmfr0, %function
nano_read_mmfr0:
    mrs x0, id_aa64mmfr0_el1
    ret

.global nano_translate_read
.type nano_translate_read, %function
nano_translate_read:
    at s1e1r, x0
    isb
    mrs x0, par_el1
    ret

/* Solo esta instrucción exacta puede recuperar el Data Abort de prueba. */
.global nano_protected_write
.type nano_protected_write, %function
nano_protected_write:
.global nano_test_store
nano_test_store:
    str x1, [x0]
    ret

.section .rodata.mmu_probe, "a", %progbits
.balign 8
.global nano_mmu_ro_probe
nano_mmu_ro_probe:
    .quad 0x4e414e4f524f4441

.section .text.cpu, "ax", %progbits
.balign 4
.global nano_read_daif
.type nano_read_daif, %function
nano_read_daif:
    mrs x0, daif
    ret

.global nano_sync_tlb
.type nano_sync_tlb, %function
nano_sync_tlb:
    dsb ishst
    tlbi vmalle1is
    dsb ish
    isb
    ret

.global nano_translate_user_read
.type nano_translate_user_read, %function
nano_translate_user_read:
    at s1e0r, x0
    isb
    mrs x0, par_el1
    ret

.global nano_translate_user_write
.type nano_translate_user_write, %function
nano_translate_user_write:
    at s1e0w, x0
    isb
    mrs x0, par_el1
    ret

.global nano_read_sp_el0
.type nano_read_sp_el0, %function
nano_read_sp_el0:
    mrs x0, sp_el0
    ret

.global nano_read_current_el
.type nano_read_current_el, %function
nano_read_current_el:
    mrs x0, CurrentEL
    lsr x0, x0, #2
    ret

.global nano_translate_write
.type nano_translate_write, %function
nano_translate_write:
    at s1e1w, x0
    isb
    mrs x0, par_el1
    ret

/* Código cargado por el alias identidad RW antes de sellarlo y publicar.
 * DminLine de CTR_EL0 en palabras de 4 bytes; limpiar hasta PoU y luego
 * invalidar I-cache completo (un CPU, alias de ejecución diferente).
 */
.global nano_sync_instruction_page
.type nano_sync_instruction_page,%function
nano_sync_instruction_page:
    mrs x1,ctr_el0
    ubfx x1,x1,#16,#4
    mov x2,#4
    lsl x1,x2,x1
    add x2,x0,#4096
1:
    dc cvau,x0
    add x0,x0,x1
    cmp x0,x2
    b.lo 1b
    dsb ish
    ic iallu
    dsb ish
    isb
    ret
.global nano_read_sp
.type nano_read_sp,%function
nano_read_sp:
    mov x0,sp
    ret
