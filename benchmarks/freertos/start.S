/* Original board glue: upstream FreeRTOS port provides SVC/IRQ handlers. */
.section .text.boot,"ax"
.global _start
_start:
    msr daifset,#0xf
    msr spsel,#1
    ldr x0,=__stack_top
    mov sp,x0
    ldr x0,=__bss_start
    ldr x1,=__bss_end
1:  cmp x0,x1
    b.hs 2f
    str xzr,[x0],#8
    b 1b
2:  mrs x0,cpacr_el1
    orr x0,x0,#(3<<20)
    msr cpacr_el1,x0
    isb
    ldr x0,=_freertos_vector_table
    msr vbar_el1,x0
    isb
    bl nb_main
3:  wfi
    b 3b

.section .text.vectors,"ax"
.balign 2048
.global _freertos_vector_table
_freertos_vector_table:
.macro V handler
    b \handler
    .space 124
.endm
    V FreeRTOS_SWI_Handler
    V FreeRTOS_IRQ_Handler
    V unexpected
    V unexpected
    V FreeRTOS_SWI_Handler
    V FreeRTOS_IRQ_Handler
    V unexpected
    V unexpected
    V unexpected
    V unexpected
    V unexpected
    V unexpected
    V unexpected
    V unexpected
    V unexpected
    V unexpected
unexpected:
    msr daifset,#0xf
    mov x0,#999
    bl nb_assert
    b unexpected
