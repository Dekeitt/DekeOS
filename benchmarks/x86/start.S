/* NanoBench x86_64 freestanding QEMU reference, Multiboot v1 entry. */
.section .multiboot,"a"
.balign 4
.long 0x1badb002,0,-0x1badb002
.section .text.boot,"ax"
.code32
.global _start
_start:
    cli
    cld
    mov $stack_top,%esp
    cmp $0x2badb002,%eax
    jne fail32
    /* Clear the page-table area, then identity-map the first 2 MiB. */
    mov $pml4,%edi
    xor %eax,%eax
    mov $(3*4096/4),%ecx
    rep stosl
    mov $pdpt,%eax
    or $3,%eax
    mov %eax,pml4
    mov $pd,%eax
    or $3,%eax
    mov %eax,pdpt
    movl $0x83,pd
    lgdt gdt_ptr
    mov %cr4,%eax
    or $0x20,%eax
    mov %eax,%cr4
    mov $pml4,%eax
    mov %eax,%cr3
    mov $0xc0000080,%ecx
    rdmsr
    or $0x100,%eax
    wrmsr
    mov %cr0,%eax
    or $0x80000000,%eax
    mov %eax,%cr0
    ljmp $0x08,$long_start
fail32:
    mov $0xf4,%dx
    mov $0x11,%eax
    outl %eax,%dx
1:  hlt
    jmp 1b

.balign 8
gdt:
    .quad 0
    .quad 0x00af9a000000ffff
    .quad 0x00cf92000000ffff
gdt_end:
gdt_ptr:
    .word gdt_end-gdt-1
    .long gdt

.code64
long_start:
    mov $0x10,%ax
    mov %ax,%ds
    mov %ax,%es
    mov %ax,%ss
    lea stack_top(%rip),%rsp
    and $-16,%rsp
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

.section .bss,"aw",@nobits
.balign 4096
pml4: .skip 4096
pdpt: .skip 4096
pd: .skip 4096
.balign 16
.skip 16384
stack_top:
.section .note.GNU-stack,"",@progbits
