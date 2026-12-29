OUTPUT_FORMAT(elf64-littleaarch64)
OUTPUT_ARCH(aarch64)
ENTRY(_start)
PHDRS {
    text PT_LOAD FLAGS(5);
    ro PT_LOAD FLAGS(4);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0xfffffffffe000000;
    .text ALIGN(4096) : { *(.text .text.*) } :text
    . = 0xfffffffffe002000;
    .rodata ALIGN(4096) : { *(.rodata .rodata.* .srodata .srodata.*) } :ro
    . = 0xfffffffffe004000;
    .data ALIGN(4096) : { *(.data .data.* .sdata .sdata.* .got .got.*) } :data
    /* Sin alinear a página: el resto de la de .data ya está reservado. */
    .bss ALIGN(16) (NOLOAD) : {
        *(.bss .bss.* .sbss .sbss.*) *(COMMON)
    } :data
    ASSERT(SIZEOF(.text) <= 8192, "text demasiado grande")
    ASSERT(SIZEOF(.rodata) > 0 && SIZEOF(.rodata) <= 8192, "rodata invalida")
    ASSERT(SIZEOF(.data) > 0 && SIZEOF(.data) <= 4096, "data invalida")
    ASSERT(SIZEOF(.bss) <= 8192, "BSS demasiado grande")
    /DISCARD/ : { *(.comment .note.GNU-stack .eh_frame .eh_frame_hdr) }
}
