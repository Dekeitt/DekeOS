ENTRY(_start)
SECTIONS {
 . = 0x40080000;
 .text : { *(.text.boot) *(.text*) }
 .rodata : { *(.rodata*) }
 .data : { *(.data*) }
 .bss (NOLOAD) : { *(.bss*) *(COMMON) . = ALIGN(16); . += 4096; __stack_top = .; }
}
