/* Identical measurement harness for the Multiboot and BareMetal OS entries. */
.section .text.payload,"ax"
.code64
.global nb_payload_entry
nb_payload_entry:
    cli
    cld
    /* COM1: disable IRQ, configure 115200 baud, 8N1. */
    mov $0x3f9,%dx
    xor %al,%al
    outb %al,%dx
    mov $0x3fb,%dx
    mov $0x80,%al
    outb %al,%dx
    mov $0x3f8,%dx
    mov $1,%al
    outb %al,%dx
    mov $0x3f9,%dx
    xor %al,%al
    outb %al,%dx
    mov $0x3fb,%dx
    mov $3,%al
    outb %al,%dx
    mov $0x3fa,%dx
    mov $0xc7,%al
    outb %al,%dx
    mov $0x3fc,%dx
    mov $3,%al
    outb %al,%dx
    lea ready(%rip),%rsi
    call puts
    mov $11,%r12d
2:  call timestamp
    mov %rax,%r13
    mov $1,%edi
    call nb_work64
    mov %rax,%r15
    call timestamp
    sub %r13,%rax
    mov %rax,%r14
    lea sample(%rip),%rsi
    call puts
    mov %r14,%rdi
    call hex64
    mov $32,%al
    call putc
    mov %r15,%rdi
    call hex64
    mov $10,%al
    call putc
    dec %r12d
    jnz 2b
    lea done(%rip),%rsi
    call puts
    mov $0xf4,%dx
    mov $0x10,%eax
    outl %eax,%dx
3:  hlt
    jmp 3b

timestamp:
    lfence
    rdtsc
    lfence
    shl $32,%rdx
    or %rdx,%rax
    ret
putc:
    mov %al,%cl
    mov $0x3fd,%dx
4:  inb %dx,%al
    test $32,%al
    jz 4b
    mov $0x3f8,%dx
    mov %cl,%al
    outb %al,%dx
    ret
puts:
    lodsb
    test %al,%al
    jz 5f
    call putc
    jmp puts
5:  ret
hex64:
    mov %rdi,%r8
    mov $16,%r9d
6:  rol $4,%r8
    mov %r8b,%al
    and $15,%al
    add $48,%al
    cmp $57,%al
    jbe 7f
    add $39,%al
7:  call putc
    dec %r9d
    jnz 6b
    ret

.section .rodata,"a"
ready: .asciz "NB X86 READY 64\n"
sample: .asciz "NB X86 SAMPLE "
done: .asciz "NB X86 DONE\n"

.section .note.GNU-stack,"",@progbits
