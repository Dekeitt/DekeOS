/* Documented native KolibriOS application header and port reservation syscall. */
.section .header,"a"
.ascii "MENUET01"
.long 1,_start,image_end,memory_end,stack_top,0,0
.section .text.boot,"ax"
.code32
.global _start
_start:
    cld
    mov $46,%eax
    xor %ebx,%ebx
    mov $0xe0,%ecx
    mov %ecx,%edx
    int $0x40
    test %eax,%eax
    jnz 1f
    call nb_run32
1:  mov $-1,%eax
    int $0x40
2:  jmp 2b
.section .note.GNU-stack,"",@progbits
