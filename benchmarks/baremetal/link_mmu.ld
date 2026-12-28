ENTRY(_start)
SECTIONS {
 . = 0x40080000;
 .text : { *(.text.boot) *(.text*) }
 .rodata : { *(.rodata*) *(.eh_frame*) }
 ASSERT(. <= 0x40200000, "code exceeds RO block")
 . = 0x40200000;
 .data : { *(.data*) *(.got*) }
 .bss (NOLOAD) : { *(.bss*) *(COMMON) . = ALIGN(16); . += 4096; __stack_top = .; }
 ASSERT(. <= 0x40400000, "data exceeds RW block")
}
