OUTPUT_FORMAT(elf32-i386)
ENTRY(nb_payload_entry)
SECTIONS {
    . = 0x1e0000;
    .payload : { KEEP(*(.text.payload)) *(.text*) *(.rodata*) }
    ASSERT(SIZEOF(.payload) <= 8192, "payload must fit in loader's 32 KiB boot window")
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) }
}
