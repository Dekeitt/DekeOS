ENTRY(_start)
MEMORY {
    rom (rx)  : ORIGIN = 0, LENGTH = 64K
    ram (rw!x): ORIGIN = 0xa00000, LENGTH = 24K
}
SECTIONS {
    .text 0 : {
        KEEP(*(.start))
        KEEP(*(.table))
        *(.text.gap) *(.rodata.gap) /* lo que quepa hasta el vector, que va en 0x200 */
        ASSERT(. <= 0x200, "no cabe antes del vector");
        . = 0x200;
        KEEP(*(.fault))
        *(.text .text.*)
        *(.rodata .rodata.*)
    } > rom
    .stack (NOLOAD) : { __ram = .; . += 1024; __stack_top = .; } > ram
    .bss (NOLOAD) : {
        *(.bss .bss.*) *(COMMON)
        . = ALIGN(16); __zero_end = .;
        *(.pixels)
        . = ALIGN(16); __ram_end = .;
    } > ram
    .data : { *(.data .data.*) *(.got .got.*) } > ram
    ASSERT(SIZEOF(.data) == 0, "no hay copia de datos al arrancar")
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) *(.ARM*) *(.debug*) }
}
