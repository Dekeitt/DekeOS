ENTRY(_start)
SECTIONS {
 . = 0x40080000;
 .text : { KEEP(*(.text.boot)) KEEP(*(.text.vectors)) *(.text*) }
 .rodata : { *(.rodata*) *(.eh_frame*) }
 .data : { *(.data*) *(.got*) }
 .bss (NOLOAD) : {
    . = ALIGN(16); __bss_start = .;
    *(.bss*) *(COMMON)
    . = ALIGN(16); __bss_end = .;
    . += 16384; __stack_top = .;
    . += 4096; __exception_stack_top = .;
 }
 /DISCARD/ : { *(.comment) *(.note*) }
}
