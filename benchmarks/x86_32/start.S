.section .header,"a"
.balign 4
.long 0x1badb002,0,-0x1badb002
.section .text.boot,"ax"
.code32
.global _start
_start:
    cli
    cld
    cmp $0x2badb002,%eax
    jne 1f
    mov $stack_top,%esp
    call nb_run32
1:  hlt
    jmp 1b
.section .note.GNU-stack,"",@progbits
