/*
 * Punto de entrada bare-metal. QEMU virt entrega el control a EL1
 * con las opciones de máquina documentadas en build.zig.
 * No usa una pila ni llamadas hasta haber inicializado el estado mínimo.
 */
.section .text.boot, "ax", %progbits
.balign 16
.global _start
.type _start, %function
_start:
    msr daifset, #0xf               // Aún no tenemos vectores de excepción.
    msr spsel, #1                  // Usar SP_ELx, no SP_EL0.
    adrp x0, __stack_top
    add x0, x0, :lo12:__stack_top
    mov sp, x0                     // AAPCS64: pila alineada a 16 bytes.

    // Inicializar BSS antes de ejecutar Zig. El linker alinea sus extremos.
    adrp x1, __bss_start
    add x1, x1, :lo12:__bss_start
    adrp x2, __bss_end
    add x2, x2, :lo12:__bss_end
1:
    cmp x1, x2
    b.hs 2f
    stp xzr, xzr, [x1], #16        // ambos extremos alineados a 16
    b 1b
2:
    mrs x0, CurrentEL
    lsr x0, x0, #2

    // Zig puede emitir instrucciones FP/Advanced SIMD. Permitirlas en EL1.
    cmp x0, #1
    b.ne 3f
    mrs x1, cpacr_el1
    orr x1, x1, #(3 << 20)
    msr cpacr_el1, x1

    // Sin MMU la RAM es Device y un acceso desalineado aborta en hardware, pero
    // QEMU 8.2 no lo emula. Con A=1 sí lo hace: el arranque se prueba con la
    // regla real. nano_mmu_enable retira el bit al pasar a memoria Normal.
    mrs x1, sctlr_el1
    orr x1, x1, #2                 // A
    msr sctlr_el1, x1
    isb
3:
    bl kernel_main                 // x0 = Exception Level real (AAPCS64).
4:
    wfe                            // Defensa si kernel_main llegara a retornar.
    b 4b
.size _start, . - _start
