/* Original NanoBench board startup for the upstream ThreadX EL1 port. */
.section .text.boot,"ax"
.global _start
_start:
    msr daifset,#0xf
    msr spsel,#1
    ldr x0,=__exception_stack_top
    mov sp,x0
    msr spsel,#0
    ldr x0,=__stack_top
    mov sp,x0
    ldr x0,=__bss_start
    ldr x1,=__bss_end
1:  cmp x0,x1
    b.hs 2f
    str xzr,[x0],#8
    b 1b
2:  ldr x0,=nb_vectors
    msr vbar_el1,x0
    isb
    bl nb_main
    b fault

.section .text.vectors,"ax"
.balign 2048
nb_vectors:
.macro slot target
    b \target
    .space 124
.endm
    slot fault
    slot irq
    slot fault
    slot fault
    slot fault
    slot irq
    slot fault
    slot fault
    slot fault
    slot fault
    slot fault
    slot fault
    slot fault
    slot fault
    slot fault
    slot fault
/* ThreadX context-save ABI: use SP_EL0, preserve interrupted x29/x30
   before handing the other registers to the upstream port. */
irq:
    msr spsel,#0
    stp x29,x30,[sp,#-16]!
    bl _tx_thread_context_save
    bl nb_irq
    b _tx_thread_context_restore
fault:
    msr daifset,#0xf
    mov x0,#999
    bl nb_assert
    b fault
