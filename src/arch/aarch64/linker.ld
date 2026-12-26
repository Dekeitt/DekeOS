/* QEMU virt-8.2: RAM desde 0x40000000; dejar hueco inicial para DTB. */
OUTPUT_FORMAT(elf64-littleaarch64)
OUTPUT_ARCH(aarch64)
ENTRY(_start)

PHDRS {
    text PT_LOAD FLAGS(5);       /* R-X */
    rodata PT_LOAD FLAGS(4);     /* R-- */
    data PT_LOAD FLAGS(6);       /* RW- */
}

SECTIONS {
    . = 0x40080000;
    __kernel_start = .;

    .text ALIGN(4096) : {
        KEEP(*(.text.boot))
        *(.text .text.*)
    } :text

    .rodata ALIGN(4096) : {
        *(.rodata .rodata.* .srodata .srodata.*)
    } :rodata

    .data ALIGN(4096) : {
        *(.data .data.* .sdata .sdata.*)
        *(.got .got.*)
    } :data

    .bss ALIGN(16) (NOLOAD) : {
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.*)
        *(COMMON)
        . = ALIGN(16);
        __bss_end = .;
    } :data

    .stack ALIGN(16) (NOLOAD) : {
        __stack_bottom = .;
        . += 16K;
        __stack_top = .;
    } :data

    __kernel_end = .;
    ASSERT(__kernel_end <= 0x42000000, "kernel fuera de RAM de 32 MiB")
    /DISCARD/ : { *(.comment .note.GNU-stack .eh_frame .eh_frame_hdr) }
}
