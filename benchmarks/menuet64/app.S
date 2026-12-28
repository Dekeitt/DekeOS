/* Original benchmark application for documented Menuet64 public ABI.
   The OS image is NOT included or downloaded by NanoBench. */
.code64
.section .header,"a"
.ascii "MENUET64"
.quad 1,_start,image_end,0x100000,0xffff0,0,0
.section .text.boot,"ax"
.global _start
_start:
    cld
    lea report(%rip),%r12
    xor %eax,%eax
    mov %cs,%ax
    and $3,%eax
    mov %rax,16(%r12)
    cmp $3,%eax
    jne failed
    lea 24(%r12),%r13
    mov $11,%r14d
1:  call stamp
    mov %rax,%r15
    mov $1,%edi
    call nb_work64
    mov %rax,8(%r13)
    call stamp
    sub %r15,%rax
    mov %rax,(%r13)
    add $16,%r13
    dec %r14d
    jnz 1b
    /* Public syscall 58/1 saves a new file to the private working floppy.
       The entire measurement is complete before any filesystem call. */
    mov $58,%eax
    mov $1,%ebx
    xor %ecx,%ecx
    mov $(report_end-report),%edx
    lea report(%rip),%r8
    lea filename(%rip),%r9
    int $0x60
    test %rax,%rax
    jne failed
    mov $16,%eax
    mov $2,%ebx
    int $0x60
    jmp exit
failed:
    /* Public debug board: emit '!' on an error, never a partial report. */
    mov $63,%eax
    mov $1,%ebx
    mov $33,%ecx
    int $0x60
exit:
    mov $512,%eax
    int $0x60
2:  jmp 2b
stamp:
    lfence
    rdtsc
    lfence
    shl $32,%rdx
    or %rdx,%rax
    ret
.section .rodata,"a"
filename: .asciz "/fd/1/NBENCH.BIN"
.section .data,"aw"
.balign 8
report:
.ascii "NBM64V1\0"
.quad 11,0
.rept 11
.quad 0,0
.endr
report_end:
.section .note.GNU-stack,"",@progbits
