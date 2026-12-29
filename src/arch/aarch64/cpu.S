/* Pequeñas operaciones de sistema que Zig no puede expresar de forma portable. */
/* Una sección por función: --gc-sections retira de cada imagen las que no usa. */
.macro FUNCTION name
.section .text.cpu.\name, "ax", %progbits
.balign 4
.global \name
.type \name, %function
\name:
.endm

FUNCTION nano_install_vectors
    adrp x0, nano_exception_vectors
    add x0, x0, :lo12:nano_exception_vectors
    msr vbar_el1, x0
    isb
    mrs x0, vbar_el1
    ret

FUNCTION nano_mask_all
    msr daifset, #0xf
    isb
    ret

FUNCTION nano_enable_irq
    dsb sy
    isb
    msr daifclr, #2             // Solo IRQ; FIQ, SError y debug siguen enmascarados.
    isb
    ret

FUNCTION nano_dsb
    dsb sy
    ret

FUNCTION nano_wait_irq
    wfi
    ret

FUNCTION nano_wait_event
    wfe
    ret

FUNCTION nano_timer_frequency
    mrs x0, cntfrq_el0
    ret

FUNCTION nano_timer_disable
    msr cntp_ctl_el0, xzr
    isb
    ret

FUNCTION nano_timer_program
    msr cntp_tval_el0, x0      // Intervalo positivo en ticks del contador.
    mov x1, #1                 // ENABLE=1, IMASK=0.
    msr cntp_ctl_el0, x1
    isb
    ret

FUNCTION nano_timer_control
    mrs x0, cntp_ctl_el0
    ret

/* Prueba síncrona: comprobar valores de registros volátiles a través de ERET. */
FUNCTION nano_exception_probe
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
 * x0=TTBR0, x1=MAIR, x2=TCR, x3=TTBR1. Las tablas y el código están en RAM identidad.
 */
FUNCTION nano_mmu_enable
    dsb sy
    msr mair_el1, x1
    msr tcr_el1, x2
    msr ttbr0_el1, x0
    msr ttbr1_el1, x3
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
    bic x3, x3, #2              // A: con memoria Normal se admiten desalineados
    msr sctlr_el1, x3
    isb
    ret

FUNCTION nano_read_sctlr
    mrs x0, sctlr_el1
    ret
FUNCTION nano_read_tcr
    mrs x0, tcr_el1
    ret
FUNCTION nano_read_mair
    mrs x0, mair_el1
    ret
FUNCTION nano_read_ttbr0
    mrs x0, ttbr0_el1
    ret
FUNCTION nano_read_ttbr1
    mrs x0, ttbr1_el1
    ret
FUNCTION nano_read_mmfr0
    mrs x0, id_aa64mmfr0_el1
    ret

FUNCTION nano_translate_read
    at s1e1r, x0
    isb
    mrs x0, par_el1
    ret

/* Solo esta instrucción exacta puede recuperar el Data Abort de prueba. */
FUNCTION nano_protected_write
.global nano_test_store
nano_test_store:
    str x1, [x0]
    ret

.section .rodata.mmu_probe, "a", %progbits
.balign 8
.global nano_mmu_ro_probe
nano_mmu_ro_probe:
    .quad 0x4e414e4f524f4441

.balign 4
FUNCTION nano_sync_tlb
    dsb ishst
    tlbi vmalle1is
    dsb ish
    isb
    ret

/* x0=ASID. Solo sus entradas nG; las globales del kernel siguen. */
FUNCTION nano_sync_tlb_asid
    lsl x0, x0, #48
    dsb ishst
    tlbi aside1is, x0
    dsb ish
    isb
    ret

/* x0=TTBR1 completo, ASID y raíz en una sola escritura: no hay instante con el
 * ASID de un proceso y las tablas de otro (TCR.A1=1). Las del kernel están en
 * TTBR0 y no cambian, así que no hace falta invalidar nada. */
FUNCTION nano_switch_space
    dsb ishst                   // tablas escritas antes, visibles al recorrido
    msr ttbr1_el1, x0
    isb
    ret

/* x0=VA de una página, global o no. */
FUNCTION nano_sync_tlb_page
    dsb ishst
    lsr x0, x0, #12
    tlbi vaae1is, x0
    dsb ish
    isb
    ret

/* Solo entradas que pasan de inválida a válida: no hay nada que invalidar. */
FUNCTION nano_sync_new_mapping
    dsb ishst
    isb
    ret

FUNCTION nano_translate_user_read
    at s1e0r, x0
    isb
    mrs x0, par_el1
    ret

FUNCTION nano_translate_user_write
    at s1e0w, x0
    isb
    mrs x0, par_el1
    ret

FUNCTION nano_write_sp_el0
    msr sp_el0, x0
    ret
FUNCTION nano_read_sp_el0
    mrs x0, sp_el0
    ret

FUNCTION nano_read_current_el
    mrs x0, CurrentEL
    lsr x0, x0, #2
    ret

FUNCTION nano_translate_write
    at s1e1w, x0
    isb
    mrs x0, par_el1
    ret

/* Código cargado por el alias identidad RW antes de sellarlo y publicar.
 * DminLine de CTR_EL0 en palabras de 4 bytes; limpiar hasta PoU y luego
 * invalidar I-cache completo (un CPU, alias de ejecución diferente).
 */
FUNCTION nano_sync_instruction_page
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
FUNCTION nano_read_sp
    mov x0,sp
    ret
