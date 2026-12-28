.section .text.boot,"ax"
.global _start
_start:
    ldr x0, =__stack_top
    mov sp, x0
    bl bench_main
1:  wfi
    b 1b
