OUTPUT_FORMAT(elf32-i386)
ENTRY(_start)
PHDRS { text PT_LOAD FLAGS(5); data PT_LOAD FLAGS(6); }
SECTIONS {
 . = 0x100000;
 .header : { KEEP(*(.header)) } :text
 .text : { *(.text.boot) *(.text*) } :text
 .rodata : { *(.rodata*) } :text
 . = ALIGN(4096);
 .data : { *(.data*) } :data
 .bss (NOLOAD) : { *(.bss*) *(COMMON) . = ALIGN(16); . += 8192; stack_top = .; } :data
 /DISCARD/ : { *(.note*) *(.comment) *(.eh_frame*) }
}
