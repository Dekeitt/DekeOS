/* Aplicaciones que se ejecutan desde la imagen del kernel, sin copiarlas. La
 * cabecera ELF, el código y las constantes comparten páginas RX: nunca se
 * escriben. Los datos se copian a memoria privada RW/NX: a la parte alta de la página
 * de pila o, si no caben ahí, a una propia. build.zig elige DATA_VA y DATA_MAX. */
OUTPUT_FORMAT(elf64-littleaarch64)
OUTPUT_ARCH(aarch64)
ENTRY(_start)
PHDRS {
    image PT_LOAD FILEHDR PHDRS FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0xfffffffffe000000 + SIZEOF_HEADERS;
    .text : { *(.text .text.*) } :image
    .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } :image
    ASSERT(. <= 0xfffffffffe004000, "imagen demasiado grande")
    . = DATA_VA;
    .data : { *(.data .data.* .sdata .sdata.* .got .got.*) } :data
    .bss ALIGN(16) (NOLOAD) : {
        *(.bss .bss.* .sbss .sbss.*) *(COMMON)
    } :data
    ASSERT(SIZEOF(.data) > 0 && ADDR(.data) == DATA_VA, "data invalida")
    ASSERT(. - ADDR(.data) <= DATA_MAX, "datos demasiado grandes")
    /DISCARD/ : { *(.comment .note.GNU-stack .eh_frame .eh_frame_hdr) }
}
