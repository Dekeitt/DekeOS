/* SysV x86_64 ABI: uint64_t nb_work64(uint64_t seed). No OS calls. */
.text
.code64
.global nb_work64
.type nb_work64,@function
nb_work64:
    mov %rdi,%rax
    movabs $6364136223846793005,%rdx
    mov $100000,%ecx
1:  imul %rdx,%rax
    add $1,%rax
    dec %ecx
    jnz 1b
    ret
.size nb_work64,.-nb_work64
.section .note.GNU-stack,"",@progbits
