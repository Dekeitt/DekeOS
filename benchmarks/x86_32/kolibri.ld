OUTPUT_FORMAT(elf32-i386)
ENTRY(_start)
SECTIONS {
 . = 0;
 .app : { KEEP(*(.header)) *(.text.boot) *(.text*) *(.rodata*) *(.data*) }
 image_end = .;
 .bss (NOLOAD) : { *(.bss*) *(COMMON) . = ALIGN(16); . += 8192; stack_top = .; }
 memory_end = .;
 /DISCARD/ : { *(.note*) *(.comment) *(.eh_frame*) }
}
