/* Arranque desde flash en 0x0. Nada se copia: el código se ejecuta donde está.
 *
 * Mapa virtual (25 bits, una sola tabla de 16 entradas de 2 MiB, también en flash):
 *   0x000000 flash, solo lectura y ejecutable     0x800000 hueco: guarda de la pila
 *   0x200000 GIC     0x400000 UART                0xa00000 RAM, no ejecutable
 *   0x600000 VirtIO                               0xc00000 hueco
 */
.section .start,"ax"
.global _start
_start:
    adr x0, table
    ldr x1, =(39 | 1<<8 | 1<<10 | 3<<12 | 1<<23)    // T0SZ=39, WBWA, ISH, sin TTBR1
    mov x2, #0xff00                                 // 0 = dispositivo, 1 = normal
    msr ttbr0_el1, x0
    msr tcr_el1, x1
    msr mair_el1, x2
    msr vbar_el1, xzr
    tlbi vmalle1
    dsb nsh
    isb
    ldr w0, =0x30d8180d                             // M, C, SA, I y WXN
    msr sctlr_el1, x0
    mov w1, #3<<20                                  // SIMD
    msr cpacr_el1, x1
    isb
    ldr w0, =__stack_top                            // bss (sin pila ni píxeles) a cero
    mov sp, x0
    ldr w1, =__zero_end
1:  stp xzr, xzr, [x0], #16
    cmp x0, x1
    b.lo 1b
    b main
    .ltorg

.section .table,"a"
.balign 128
table:
    .quad 0x00000000 | 0x785 | 1<<54                // normal, solo lectura
    .quad 0x08000000 | 0x401 | 3<<53
    .quad 0x09000000 | 0x401 | 3<<53
    .quad 0x0a000000 | 0x401 | 3<<53
    .quad 0
    .quad 0x40000000 | 0x705 | 3<<53                // normal, no ejecutable
    .fill 10, 8, 0

/* Todo está enmascarado, así que solo puede llegar una excepción síncrona: un fallo.
 * El sistema vuelve a arrancar desde ROM y recupera la sesión del disco. */
.section .fault,"ax"
    mov w0, #0x400000
    mov w1, #'R'
    str w1, [x0]
    b _start
