/* El kernel conserva por syscall solo q0-q3 y cambia q4-q31, FPCR y FPSR al
 * entrar otro proceso. Estas dos rutinas lo comprueban desde EL0.
 */
.macro EACH_HIGH op
    .irp n,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    \op \n
    .endr
.endm
.macro FILL n
    add x9,x4,#\n
    dup v\n\().2d,x9
.endm
.macro CHECK n
    add x9,x4,#\n
    mov x10,v\n\().d[0]
    mov x11,v\n\().d[1]
    eor x10,x10,x9
    eor x11,x11,x9
    orr x12,x12,x10
    orr x12,x12,x11
.endm
.macro GATHER n
    mov x10,v\n\().d[0]
    mov x11,v\n\().d[1]
    orr x0,x0,x10
    orr x0,x0,x11
.endm

/* nano_call con x4=semilla propia del proceso en los 28 registros altos, FPCR y
 * FPSR. Devuelve el resultado de la syscall, o -1000 si alguno volvió cambiado. */
.section .text.nano_simd_call,"ax",%progbits
.balign 4
.global nano_simd_call
.type nano_simd_call,%function
nano_simd_call:
    stp d8,d9,[sp,#-64]!
    stp d10,d11,[sp,#16]
    stp d12,d13,[sp,#32]
    stp d14,d15,[sp,#48]
    EACH_HIGH FILL
    and x13,x4,#3
    lsl x13,x13,#22                 // modo de redondeo
    msr fpcr,x13
    and x14,x4,#31                  // excepciones acumuladas
    msr fpsr,x14
    mov x8,x0
    mov x0,x1
    mov x1,x2
    mov x2,x3
    svc #0
    mrs x12,fpcr
    eor x12,x12,x13
    mrs x9,fpsr
    eor x9,x9,x14
    orr x12,x12,x9
    EACH_HIGH CHECK
    msr fpcr,xzr
    msr fpsr,xzr
    cbz x12,1f
    mov x0,#-1000
1:  ldp d10,d11,[sp,#16]
    ldp d12,d13,[sp,#32]
    ldp d14,d15,[sp,#48]
    ldp d8,d9,[sp],#64
    ret
.size nano_simd_call,.-nano_simd_call

/* OR de todo el estado SIMD alto: 0 en un proceso recién creado, aunque el
 * anterior dejara datos en los registros. */
.section .text.nano_simd_residue,"ax",%progbits
.balign 4
.global nano_simd_residue
.type nano_simd_residue,%function
nano_simd_residue:
    mrs x0,fpcr
    mrs x9,fpsr
    orr x0,x0,x9
    EACH_HIGH GATHER
    ret
.size nano_simd_residue,.-nano_simd_residue
