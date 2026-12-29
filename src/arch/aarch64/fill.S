/* Relleno de rectángulos de 32 bits por píxel. Solo con la MMU activa: los
 * stores tienen alineación de píxel, válida en memoria Normal pero no en Device.
 * Usa únicamente q0, que el frame de excepción preserva.
 */
.arch_extension fp
.arch_extension simd
.section .text.nano_fill_rows,"ax",%progbits
.balign 16
.global nano_fill_rows
.type nano_fill_rows,%function
nano_fill_rows:                     // x0=primer píxel, x1=ancho>0, x2=filas>0,
    dup v0.4s,w4                    // x3=píxeles entre filas, w4=valor
    lsl x3,x3,#2
    cmp x1,#4
    b.lo 7f
    lsl x5,x1,#2
    sub x5,x5,#16                   // último bloque de la fila, solapado
1:  mov x6,x0
    subs x7,x1,#32
    b.lo 3f
2:  stp q0,q0,[x6],#128
    stp q0,q0,[x6,#-96]
    stp q0,q0,[x6,#-64]
    stp q0,q0,[x6,#-32]
    subs x7,x7,#32
    b.hs 2b
3:  tbz x1,#4,4f                    // bits bajos del ancho = resto 0..31
    stp q0,q0,[x6],#32
    stp q0,q0,[x6],#32
4:  tbz x1,#3,5f
    stp q0,q0,[x6],#32
5:  tbz x1,#2,6f
    str q0,[x6]
6:  str q0,[x0,x5]
    add x0,x0,x3
    subs x2,x2,#1
    b.ne 1b
    ret
7:  tbz x1,#1,8f                    // glifos: 1, 2 o 3 píxeles
    str d0,[x0]
    tbz x1,#0,9f
    str s0,[x0,#8]
    b 9f
8:  str s0,[x0]
9:  add x0,x0,x3
    subs x2,x2,#1
    b.ne 7b
    ret
.size nano_fill_rows,.-nano_fill_rows
