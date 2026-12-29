/* Aplicaciones que se ejecutan desde la imagen del kernel, sin copiarlas. La
 * cabecera ELF, el código y las constantes comparten páginas RX: nunca se
 * escriben. Los datos van aparte y se copian a una página privada RW/NX. */
OUTPUT_FORMAT(elf64-littleaarch64)
OUTPUT_ARCH(aarch64)
ENTRY(_start)
PHDRS {
    image PT_LOAD FILEHDR PHDRS FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0xc0000000 + SIZEOF_HEADERS;
    .text : { *(.text .text.*) } :image
    .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } :image
    ASSERT(. <= 0xc0004000, "imagen demasiado grande")
    . = 0xc0004000;
    .data ALIGN(4096) : { *(.data .data.* .sdata .sdata.* .got .got.*) } :data
    /* Sin alinear a página: el resto de la de .data ya está reservado. */
    .bss ALIGN(16) (NOLOAD) : {
        *(.bss .bss.* .sbss .sbss.*) *(COMMON)
    } :data
    ASSERT(SIZEOF(.data) > 0 && SIZEOF(.data) <= 4096, "data invalida")
    ASSERT(SIZEOF(.bss) <= 8192, "BSS demasiado grande")
    /DISCARD/ : { *(.comment .note.GNU-stack .eh_frame .eh_frame_hdr) }
}
