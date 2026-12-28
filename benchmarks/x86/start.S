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
    jmp nb_payload_entry

.section .bss,"aw",@nobits
.balign 4096
pml4: .skip 4096
pdpt: .skip 4096
pd: .skip 4096
.balign 16
.skip 16384
stack_top:
.section .note.GNU-stack,"",@progbits
