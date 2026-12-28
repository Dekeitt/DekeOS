/* Shared IA-32 measurement harness. Only output occurs outside timed work. */
.code32
.text
.global nb_run32
nb_run32:
    cld
    mov $ready,%esi
    call puts
    xor %eax,%eax
    mov %cs,%ax
    and $3,%al
    add $48,%al
    call putc
    mov $10,%al
    call putc
    mov $11,%ebp
1:  call stamp
    mov %eax,start_lo
    mov %edx,start_hi
    mov $1,%eax
    xor %edx,%edx
    call nb_work32
    mov %eax,result_lo
    mov %edx,result_hi
    call stamp
    sub start_lo,%eax
    sbb start_hi,%edx
    mov %eax,ticks_lo
    mov %edx,ticks_hi
    mov $sample,%esi
    call puts
    mov ticks_hi,%eax
    call hex32
    mov ticks_lo,%eax
    call hex32
    mov $32,%al
    call putc
    mov result_hi,%eax
    call hex32
    mov result_lo,%eax
    call hex32
    mov $10,%al
    call putc
    dec %ebp
    jnz 1b
    mov $done,%esi
    call puts
    ret
stamp:
    lfence
    rdtsc
    lfence
    ret
/* QEMU debugcon at 0xe0, reserved explicitly by the Kolibri app. */
putc:
    push %edx
    mov $0xe0,%dx
    outb %al,%dx
    pop %edx
    ret
puts:
    lodsb
    test %al,%al
    jz 2f
    call putc
    jmp puts
2:  ret
hex32:
    mov %eax,%esi
    mov $8,%ecx
3:  rol $4,%esi
    mov %esi,%eax
    and $15,%al
    add $48,%al
    cmp $57,%al
    jbe 4f
    add $39,%al
4:  call putc
    dec %ecx
    jnz 3b
    ret
.section .rodata,"a"
ready: .asciz "NB X86 READY 32 "
sample: .asciz "NB X86 SAMPLE "
done: .asciz "NB X86 DONE\n"
.section .bss,"aw",@nobits
.balign 4
start_lo: .skip 4
start_hi: .skip 4
result_lo: .skip 4
result_hi: .skip 4
ticks_lo: .skip 4
ticks_hi: .skip 4
.section .note.GNU-stack,"",@progbits
