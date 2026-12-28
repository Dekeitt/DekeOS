/* memset/memcpy/memmove para kernel y programas EL0.
 *
 * En ReleaseSmall compiler_rt recorre byte a byte (~3 instrucciones/byte).
 * Estos símbolos fuertes sustituyen a los débiles de compiler_rt.
 *
 * Contrato: TODOS los accesos están alineados a su tamaño. El kernel usa estas
 * rutinas antes de activar la MMU, cuando la RAM se comporta como Device y un
 * acceso desalineado aborta. Por lo mismo no se usa DC ZVA. Los vectores
 * preservan q0-q31, así que usar SIMD aquí no altera el contexto de EL0.
 */
.section .text.memset,"ax",%progbits
.balign 16
.global memset
.type memset,%function
memset:                             // x0=destino, w1=byte, x2=n; devuelve x0
    mov x3,x0
    cmp x2,#16
    b.lo 5f
    dup v0.16b,w1
    neg x4,x3                       // bytes hasta la siguiente frontera de 16
    ands x4,x4,#15
    b.eq 1f
    sub x2,x2,x4
    tbz x4,#0,11f
    str b0,[x3],#1
11: tbz x4,#1,12f
    str h0,[x3],#2
12: tbz x4,#2,13f
    str s0,[x3],#4
13: tbz x4,#3,1f
    str d0,[x3],#8
1:  subs x2,x2,#64
    b.lo 3f
2:  stp q0,q0,[x3]
    stp q0,q0,[x3,#32]
    add x3,x3,#64
    subs x2,x2,#64
    b.hs 2b
3:  tbz x2,#5,31f                   // bits bajos de x2 = resto (0..63)
    stp q0,q0,[x3],#32
31: tbz x2,#4,32f
    str q0,[x3],#16
32: tbz x2,#3,33f
    str d0,[x3],#8
33: tbz x2,#2,34f
    str s0,[x3],#4
34: tbz x2,#1,35f
    str h0,[x3],#2
35: tbz x2,#0,36f
    str b0,[x3]
36: ret
5:  cbz x2,7f
6:  strb w1,[x3],#1
    subs x2,x2,#1
    b.ne 6b
7:  ret
.size memset,.-memset

.section .text.memcpy,"ax",%progbits
.balign 16
.global memcpy
.type memcpy,%function
memcpy:                             // x0=destino, x1=origen, x2=n; devuelve x0
    mov x3,x0
    cmp x2,#16
    b.lo 8f
    eor x4,x0,x1
    tst x4,#7
    b.ne 8f                         // desalineación mutua: solo bytes
1:  tst x3,#15                      // alinear destino a 16
    b.eq 2f
    ldrb w5,[x1],#1
    strb w5,[x3],#1
    sub x2,x2,#1
    b 1b
2:  tst x4,#8
    b.ne 5f
    subs x2,x2,#64                  // origen y destino alineados a 16
    b.lo 4f
3:  ldp q0,q1,[x1]
    ldp q2,q3,[x1,#32]
    add x1,x1,#64
    stp q0,q1,[x3]
    stp q2,q3,[x3,#32]
    add x3,x3,#64
    subs x2,x2,#64
    b.hs 3b
4:  and x2,x2,#63
5:  subs x2,x2,#16                  // pares de 8 bytes, válido en ambos casos
    b.lo 7f
6:  ldp x5,x6,[x1],#16
    stp x5,x6,[x3],#16
    subs x2,x2,#16
    b.hs 6b
7:  and x2,x2,#15
8:  cbz x2,10f
9:  ldrb w5,[x1],#1
    strb w5,[x3],#1
    subs x2,x2,#1
    b.ne 9b
10: ret
.size memcpy,.-memcpy

.section .text.memmove,"ax",%progbits
.balign 16
.global memmove
.type memmove,%function
memmove:
    sub x4,x0,x1
    cmp x4,x2                       // sin signo: destino<origen o disjuntos
    b.hs memcpy                     // copiar hacia delante es seguro
    add x3,x0,x2
    add x1,x1,x2
    cbz x2,2f
1:  ldrb w5,[x1,#-1]!
    strb w5,[x3,#-1]!
    subs x2,x2,#1
    b.ne 1b
2:  ret
.size memmove,.-memmove
