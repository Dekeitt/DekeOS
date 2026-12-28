/* LCG modulo 2^64 on IA-32; input/output EDX:EAX, callee-saved GPRs preserved. */
.text
.code32
.global nb_work32
.type nb_work32,@function
nb_work32:
    push %ebx
    push %esi
    push %edi
    mov $100000,%ecx
    mov $0x4c957f2d,%ebx
1:  mov %eax,%esi
    mov %edx,%edi
    mull %ebx
    imul %ebx,%edi
    add %edi,%edx
    imul $0x5851f42d,%esi,%esi
    add %esi,%edx
    add $1,%eax
    adc $0,%edx
    dec %ecx
    jnz 1b
    pop %edi
    pop %esi
    pop %ebx
    ret
.size nb_work32,.-nb_work32
.section .note.GNU-stack,"",@progbits
