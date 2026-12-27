/*
 * VBAR_EL1 → 16 entradas de 128 bytes, total 2048 bytes.
 * Las entradas solo saltan a stubs; no clobber de registros antes de salvarlos.
 * Frame de 816 bytes: ver Frame en exceptions.zig y sus asserts de compilación.
 */
.section .text.vectors, "ax", %progbits
.balign 2048
.global nano_exception_vectors
.type nano_exception_vectors, %object
nano_exception_vectors:
.macro VECTOR_ENTRY number
    b nano_vector_stub_\number
    .space 124
.endm
    VECTOR_ENTRY 0       // EL1, SP_EL0, sync
    VECTOR_ENTRY 1       // EL1, SP_EL0, IRQ
    VECTOR_ENTRY 2       // EL1, SP_EL0, FIQ
    VECTOR_ENTRY 3       // EL1, SP_EL0, SError
    VECTOR_ENTRY 4       // EL1, SP_EL1, sync (soportada)
    VECTOR_ENTRY 5       // EL1, SP_EL1, IRQ  (soportada)
    VECTOR_ENTRY 6
    VECTOR_ENTRY 7
    VECTOR_ENTRY 8       // EL inferior AArch64 sync (probe)
    VECTOR_ENTRY 9
    VECTOR_ENTRY 10
    VECTOR_ENTRY 11
    VECTOR_ENTRY 12      // EL inferior AArch32
    VECTOR_ENTRY 13
    VECTOR_ENTRY 14
    VECTOR_ENTRY 15
.global nano_exception_vectors_end
nano_exception_vectors_end:
.size nano_exception_vectors, nano_exception_vectors_end - nano_exception_vectors

.section .text.vector_stubs, "ax", %progbits
.balign 4
.macro VECTOR_STUB number
nano_vector_stub_\number:
    // Incluso para un vector SP0 inesperado, usar la pila conocida SP_EL1.
    // EL1h (4/5) y EL0 AArch64 controlado (8/9) pueden retornar.
    msr spsel, #1
    sub sp, sp, #816
    stp x0, x1, [sp, #0]
    mov x0, #\number
    str x0, [sp, #248]
    b nano_exception_common
.endm
    VECTOR_STUB 0
    VECTOR_STUB 1
    VECTOR_STUB 2
    VECTOR_STUB 3
    VECTOR_STUB 4
    VECTOR_STUB 5
    VECTOR_STUB 6
    VECTOR_STUB 7
    VECTOR_STUB 8
    VECTOR_STUB 9
    VECTOR_STUB 10
    VECTOR_STUB 11
    VECTOR_STUB 12
    VECTOR_STUB 13
    VECTOR_STUB 14
    VECTOR_STUB 15

nano_exception_common:
    stp x2, x3, [sp, #16]
    stp x4, x5, [sp, #32]
    stp x6, x7, [sp, #48]
    stp x8, x9, [sp, #64]
    stp x10, x11, [sp, #80]
    stp x12, x13, [sp, #96]
    stp x14, x15, [sp, #112]
    stp x16, x17, [sp, #128]
    stp x18, x19, [sp, #144]
    stp x20, x21, [sp, #160]
    stp x22, x23, [sp, #176]
    stp x24, x25, [sp, #192]
    stp x26, x27, [sp, #208]
    stp x28, x29, [sp, #224]
    str x30, [sp, #240]

    mrs x0, elr_el1
    mrs x1, spsr_el1
    stp x0, x1, [sp, #256]
    mrs x0, esr_el1
    mrs x1, far_el1
    stp x0, x1, [sp, #272]
    mrs x0, fpcr
    mrs x1, fpsr
    stp x0, x1, [sp, #288]

    // La interrupción es asíncrona: preservar todo SIMD, no solo callee-saved.
    stp q0, q1, [sp, #304]
    stp q2, q3, [sp, #336]
    stp q4, q5, [sp, #368]
    stp q6, q7, [sp, #400]
    stp q8, q9, [sp, #432]
    stp q10, q11, [sp, #464]
    stp q12, q13, [sp, #496]
    stp q14, q15, [sp, #528]
    stp q16, q17, [sp, #560]
    stp q18, q19, [sp, #592]
    stp q20, q21, [sp, #624]
    stp q22, q23, [sp, #656]
    stp q24, q25, [sp, #688]
    stp q26, q27, [sp, #720]
    stp q28, q29, [sp, #752]
    stp q30, q31, [sp, #784]

    mov x0, sp
    bl nano_handle_exception
    // x0 = frame a restaurar; puede estar en la pila de otro hilo EL1.
    mov sp, x0

.global nano_restore_exception_frame
nano_restore_exception_frame:
    ldp q0, q1, [sp, #304]
    ldp q2, q3, [sp, #336]
    ldp q4, q5, [sp, #368]
    ldp q6, q7, [sp, #400]
    ldp q8, q9, [sp, #432]
    ldp q10, q11, [sp, #464]
    ldp q12, q13, [sp, #496]
    ldp q14, q15, [sp, #528]
    ldp q16, q17, [sp, #560]
    ldp q18, q19, [sp, #592]
    ldp q20, q21, [sp, #624]
    ldp q22, q23, [sp, #656]
    ldp q24, q25, [sp, #688]
    ldp q26, q27, [sp, #720]
    ldp q28, q29, [sp, #752]
    ldp q30, q31, [sp, #784]

    ldp x0, x1, [sp, #288]
    msr fpcr, x0
    msr fpsr, x1
    ldp x0, x1, [sp, #256]
    msr elr_el1, x0
    msr spsr_el1, x1

    ldp x2, x3, [sp, #16]
    ldp x4, x5, [sp, #32]
    ldp x6, x7, [sp, #48]
    ldp x8, x9, [sp, #64]
    ldp x10, x11, [sp, #80]
    ldp x12, x13, [sp, #96]
    ldp x14, x15, [sp, #112]
    ldp x16, x17, [sp, #128]
    ldp x18, x19, [sp, #144]
    ldp x20, x21, [sp, #160]
    ldp x22, x23, [sp, #176]
    ldp x24, x25, [sp, #192]
    ldp x26, x27, [sp, #208]
    ldp x28, x29, [sp, #224]
    ldr x30, [sp, #240]
    ldp x0, x1, [sp, #0]
    add sp, sp, #816
    eret
