OUTPUT_FORMAT(elf32-i386)
ENTRY(_start)
PHDRS {
    text PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0x100000;
    .multiboot : { KEEP(*(.multiboot)) } :text
    .text : { *(.text.boot) *(.text*) } :text
    .rodata : { *(.rodata*) } :text
    . = ALIGN(4096);
    .data : { *(.data*) } :data
    .bss (NOLOAD) : { *(.bss*) *(COMMON) } :data
    ASSERT(. <= 0x200000, "image must fit the identity-mapped 2 MiB")
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) }
}
