/* QEMU virt-8.2: RAM desde 0x40000000; dejar hueco inicial para DTB. build.zig
 * sustituye KERNEL_BASE y STACK_SIZE. */
OUTPUT_FORMAT(elf64-littleaarch64)
OUTPUT_ARCH(aarch64)
ENTRY(_start)

PHDRS {
    text PT_LOAD FLAGS(5);       /* R-X */
    rodata PT_LOAD FLAGS(4);     /* R-- */
    data PT_LOAD FLAGS(6);       /* RW- */
}

SECTIONS {
    . = KERNEL_BASE;
    __kernel_start = .;

    .text ALIGN(4096) : {
        __text_start = .;
        KEEP(*(.text.boot))
        /* La tabla de vectores se alinea a 2 KiB: el hueco lo ocupan las
         * rutinas de ensamblador, juntas y sin gastar otra página. */
        *(.text.cpu.*)
        *(.text.vector_stubs .text.user_resume .text.nano_fp_* .text.nano_fill_rows)
        *(.text.mem_asm.*) /* no las de compiler_rt: en Debug no caben */
        KEEP(*(.text.vectors))
        *(.text .text.*)
    } :text

    __text_end = ALIGN(., 4096);
    .rodata ALIGN(4096) : {
        __rodata_start = .;
        *(.rodata.pages.*) /* primero: ya alineadas, sin huecos */
        *(.rodata .rodata.* .srodata .srodata.*)
    } :rodata

    __rodata_end = ALIGN(., 4096);
    .data ALIGN(4096) : {
        __data_start = .;
        *(.data .data.* .sdata .sdata.*)
        *(.got .got.*)
    } :data

    .bss ALIGN(128) (NOLOAD) : {
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.*)
        *(COMMON)
        . = ALIGN(16);
        __bss_end = .;
    } :data

    .stack ALIGN(16) (NOLOAD) : {
        __stack_bottom = .;
        . += STACK_SIZE;
        __stack_top = .;
    } :data

    __kernel_end = ALIGN(., 4096);
    ASSERT(__text_end == __rodata_start, "frontera text/rodata")
    ASSERT(__rodata_end == __data_start, "frontera rodata/data")
    ASSERT((nano_exception_vectors & 0x7ff) == 0, "VBAR no alineada a 2048")
    ASSERT((nano_exception_vectors_end - nano_exception_vectors) == 2048, "tabla de vectores incorrecta")
    ASSERT(__kernel_end <= 0x42000000, "kernel fuera de RAM de 32 MiB")
    /DISCARD/ : { *(.comment .note.GNU-stack .eh_frame .eh_frame_hdr) }
}

ASSERT(nano_exception_vectors == __text_start + 2048, "las rutinas no caben antes de los vectores")
