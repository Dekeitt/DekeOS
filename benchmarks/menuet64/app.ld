OUTPUT_FORMAT(elf64-x86-64)
ENTRY(_start)
SECTIONS {
 . = 0;
 .app : { KEEP(*(.header)) *(.text.boot) *(.text*) *(.rodata*) *(.data*) }
 image_end = .;
 ASSERT(image_end < 0xff000, "application exceeds memory budget")
 /DISCARD/ : { *(.note*) *(.comment) *(.eh_frame*) }
}
