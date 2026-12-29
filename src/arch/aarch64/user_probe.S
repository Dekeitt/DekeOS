/* Puente acotado EL1h -> EL0t. No es ABI de aplicaciones.
 * x0=entry, x1=SP_EL0, x2..x7=seis argumentos del programa de prueba.
 * Guardar estado callee-saved de boot (incluye q8-q15 completos), FP y SP_EL0.
 * Preservar el SP_EL1: los vectores 8/9 salvan frame sobre este stack.
 */
.section .text.user_bridge,"ax",%progbits
.balign 4
.macro SAVE_BOOT_CONTEXT
    sub sp, sp, #272
    stp x19,x20,[sp,#0]
    stp x21,x22,[sp,#16]
    stp x23,x24,[sp,#32]
    stp x25,x26,[sp,#48]
    stp x27,x28,[sp,#64]
    stp x29,x30,[sp,#80]
    stp q8,q9,[sp,#96]
    stp q10,q11,[sp,#128]
    stp q12,q13,[sp,#160]
    stp q14,q15,[sp,#192]
    mrs x8,fpcr
    mrs x9,fpsr
    stp x8,x9,[sp,#224]
    mrs x8,sp_el0
    mrs x9,daif
    stp x8,x9,[sp,#240]
    // Comprobar el SP_EL1 de la continuación con un valor conocido.
    mov x8,sp
    str x8,[sp,#256]
.endm
.global nano_enter_user
.type nano_enter_user,%function
nano_enter_user:
    SAVE_BOOT_CONTEXT
    msr elr_el1,x0
    msr sp_el0,x1
    mov x8,#0x340 // EL0t, D/A/F masked, I=0.
    msr spsr_el1,x8
    mov x0,x2
    mov x1,x3
    mov x2,x4
    mov x3,x5
    mov x4,x6
    mov x5,x7
    // No exponer registros previos del kernel a EL0.
    mov x6,xzr
    mov x7,xzr
    mov x8,xzr
    mov x9,xzr
    mov x10,xzr
    mov x11,xzr
    mov x12,xzr
    mov x13,xzr
    mov x14,xzr
    mov x15,xzr
    mov x16,xzr
    mov x17,xzr
    mov x18,xzr
    mov x19,xzr
    mov x20,xzr
    mov x21,xzr
    mov x22,xzr
    mov x23,xzr
    mov x24,xzr
    mov x25,xzr
    mov x26,xzr
    mov x27,xzr
    mov x28,xzr
    mov x29,xzr
    mov x30,xzr
    msr fpcr,xzr
    msr fpsr,xzr
    eor v0.16b,v0.16b,v0.16b
    eor v1.16b,v1.16b,v1.16b
    eor v2.16b,v2.16b,v2.16b
    eor v3.16b,v3.16b,v3.16b
    eor v4.16b,v4.16b,v4.16b
    eor v5.16b,v5.16b,v5.16b
    eor v6.16b,v6.16b,v6.16b
    eor v7.16b,v7.16b,v7.16b
    eor v8.16b,v8.16b,v8.16b
    eor v9.16b,v9.16b,v9.16b
    eor v10.16b,v10.16b,v10.16b
    eor v11.16b,v11.16b,v11.16b
    eor v12.16b,v12.16b,v12.16b
    eor v13.16b,v13.16b,v13.16b
    eor v14.16b,v14.16b,v14.16b
    eor v15.16b,v15.16b,v15.16b
    eor v16.16b,v16.16b,v16.16b
    eor v17.16b,v17.16b,v17.16b
    eor v18.16b,v18.16b,v18.16b
    eor v19.16b,v19.16b,v19.16b
    eor v20.16b,v20.16b,v20.16b
    eor v21.16b,v21.16b,v21.16b
    eor v22.16b,v22.16b,v22.16b
    eor v23.16b,v23.16b,v23.16b
    eor v24.16b,v24.16b,v24.16b
    eor v25.16b,v25.16b,v25.16b
    eor v26.16b,v26.16b,v26.16b
    eor v27.16b,v27.16b,v27.16b
    eor v28.16b,v28.16b,v28.16b
    eor v29.16b,v29.16b,v29.16b
    eor v30.16b,v30.16b,v30.16b
    eor v31.16b,v31.16b,v31.16b
    isb
    eret
.size nano_enter_user,.-nano_enter_user

/* Reanudar frame EL0 guardado sin dejar SP_EL1 apuntando a memoria estática.
 * x0=Frame de kernel, x1=SP_EL0 guardado. Copiar al stack real del puente
 * y reutilizar el restaurador completo de los vectores.
 */
.section .text.user_resume,"ax",%progbits
.balign 4
.global nano_resume_user
.type nano_resume_user,%function
nano_resume_user:
    SAVE_BOOT_CONTEXT
    msr sp_el0,x1
    sub sp,sp,#816
    mov x2,sp
    // 816 = 12*64 + 48. q0-q3 se recargan después desde el propio frame.
    mov x3,#12
1:
    ldp q0,q1,[x0],#64
    ldp q2,q3,[x0,#-32]
    stp q0,q1,[x2],#64
    stp q2,q3,[x2,#-32]
    subs x3,x3,#1
    b.ne 1b
    ldp q0,q1,[x0]
    ldr q2,[x0,#32]
    stp q0,q1,[x2]
    str q2,[x2,#32]
    b nano_restore_exception_frame
.size nano_resume_user,.-nano_resume_user
.section .text.user_bridge,"ax",%progbits

/* Solo el despacho de finalización validado puede redirigir aquí con EL1h.
 * ERET ha devuelto SP_EL1 exactamente a la base del marco del puente.
 */
.global nano_user_return
.type nano_user_return,%function
nano_user_return:
    ldr x8,[sp,#256]
    mov x9,sp
    cmp x8,x9
    b.ne 1f
    ldp x8,x9,[sp,#224]
    msr fpcr,x8
    msr fpsr,x9
    ldp x8,x9,[sp,#240]
    msr sp_el0,x8
    // El llamador exigió IRQ enmascaradas; restaurar su DAIF exacto.
    msr daif,x9
    ldp q8,q9,[sp,#96]
    ldp q10,q11,[sp,#128]
    ldp q12,q13,[sp,#160]
    ldp q14,q15,[sp,#192]
    ldp x19,x20,[sp,#0]
    ldp x21,x22,[sp,#16]
    ldp x23,x24,[sp,#32]
    ldp x25,x26,[sp,#48]
    ldp x27,x28,[sp,#64]
    ldp x29,x30,[sp,#80]
    add sp,sp,#272
    mov x0,#1
    ret
1:
    brk #0x4e43
    b 1b
.size nano_user_return,.-nano_user_return

/* Una página dedicada, NO ejecutable en el mapa del kernel y sin relocaciones.
 * Solo la hoja alias EL0 RO/X la convierte en código. No mezclar secretos
 * ni código de kernel con los bytes de esta página.
 * x0=data, x1=kernel sentinel, x2=MMIO, x3=code VA, x4=guard, x5=data PA.
 */
.section .rodata.user_probe,"a",%progbits
.balign 4096
.global nano_user_page
nano_user_page:
    // GPR no usados por el contrato de prueba llegan a cero.
    cbnz x6,9f
    cbnz x7,9f
    cbnz x19,9f
    cbnz x30,9f
    umov x6,v0.d[0]
    cbnz x6,9f
    umov x6,v31.d[1]
    cbnz x6,9f
    mov x6,#0x6e41
    str x6,[x0]
    ldr x7,[x0]
    cmp x7,x6
    b.ne 9f
    sub sp,sp,#16
    str x6,[sp]
    ldr x7,[sp]
    cmp x7,x6
    b.ne 9f
    add sp,sp,#16
.global nano_user_kernel_read
nano_user_kernel_read:
    ldr x7,[x1]
.global nano_user_kernel_write
nano_user_kernel_write:
    str x6,[x1]
.global nano_user_mmio_read
nano_user_mmio_read:
    ldr w7,[x2]
.global nano_user_code_write
nano_user_code_write:
    str wzr,[x3]
    blr x0 // Instruction Abort: ELR/FAR = VA de datos, no PC del BLR.
.global nano_user_after_nx
nano_user_after_nx:
.global nano_user_guard_read
nano_user_guard_read:
    ldr x7,[x4]
.global nano_user_alias_read
nano_user_alias_read:
    ldr x7,[x5]
.global nano_user_wait
nano_user_wait:
    ldr x7,[x0,#8]
    cbz x7,nano_user_wait
    cmp x7,#1
    b.ne 9f
    // Protocolo privado: el manejador exige fase, PC, modo y todos los datos.
    svc #0x4e42
.global nano_user_after_svc
nano_user_after_svc:
9:
    brk #0x4e44
    b 9b
.global nano_user_program_end
nano_user_program_end:

/* ABI experimental de syscalls. x8=id, x0..x5=argumentos, x0=resultado.
 * El segundo programa EL0 reutiliza la misma pagina y marcos: conserva
 * la autoprueba original y el SVC privado de arriba.
 */
.macro sys_call immediate=0
    add x28,x28,#1
    svc #\immediate
.endm
.macro write_ok length
    mov x0,#1
    mov x2,#\length
    mov x8,#1
    sys_call
    cmp x0,#\length
    b.ne nano_syscall_fail
.endm
.macro write_error fd,length,errno
    mov x0,#\fd
    mov x2,#\length
    mov x8,#1
    sys_call
    cmn x0,#\errno
    b.ne nano_syscall_fail
.endm
.balign 4
.global nano_syscall_entry
nano_syscall_entry:
    mov x19,x0 // datos
    mov x20,x1 // dato kernel
    mov x21,x2 // MMIO
    mov x22,x3 // codigo
    mov x23,x4 // hueco
    mov x24,x5 // alias fisico
    mov x25,sp
    mov x26,#0x5678
    mov x28,xzr

    // 1. info(version), contexto completo: flags, PC, SP, GPR, FP/SIMD.
    mov x0,#0
    mov x1,#0x111
    mov x2,#0x222
    mov x3,#0x333
    mov x4,#0x444
    mov x5,#0x555
    mov x8,#0
    mov x9,#0x1234
    mov x11,#0x400000
    msr fpcr,x11
    mov x10,#1
    msr fpsr,x10
    movi v0.16b,#0xa5
    movi v31.16b,#0x5a
    cmp xzr,xzr
    sys_call
    b.ne nano_syscall_fail
    cmp x0,#1
    b.ne nano_syscall_fail
    cmp x1,#0x111
    b.ne nano_syscall_fail
    cmp x2,#0x222
    b.ne nano_syscall_fail
    cmp x3,#0x333
    b.ne nano_syscall_fail
    cmp x4,#0x444
    b.ne nano_syscall_fail
    cmp x5,#0x555
    b.ne nano_syscall_fail
    cbnz x8,nano_syscall_fail
    mov x10,#0x1234
    cmp x9,x10
    b.ne nano_syscall_fail
    mov x10,#0x5678
    cmp x26,x10
    b.ne nano_syscall_fail
    mov x10,sp
    cmp x10,x25
    b.ne nano_syscall_fail
    mrs x10,fpcr
    cmp x10,x11
    b.ne nano_syscall_fail
    mrs x10,fpsr
    cmp x10,#1
    b.ne nano_syscall_fail
    umov w10,v0.b[0]
    cmp w10,#0xa5
    b.ne nano_syscall_fail
    umov w10,v0.b[15]
    cmp w10,#0xa5
    b.ne nano_syscall_fail
    umov w10,v31.b[0]
    cmp w10,#0x5a
    b.ne nano_syscall_fail
    umov w10,v31.b[15]
    cmp w10,#0x5a
    b.ne nano_syscall_fail

    // 2. info(ticks) antes de esperar IRQ; 3. info(max_write).
    mov x0,#1
    mov x8,#0
    sys_call
    cmp x0,#1
    b.lt nano_syscall_fail
    mov x27,x0
    mov x0,#2
    mov x8,#0
    sys_call
    cmp x0,#256
    b.ne nano_syscall_fail

    // 4..8. Selectores/IDs no soportados e inmediatos ajenos a SVC #0.
    mov x0,#99
    mov x8,#0
    sys_call
    cmn x0,#22
    b.ne nano_syscall_fail
    mov x8,#99
    sys_call
    cmn x0,#38
    b.ne nano_syscall_fail
    movz x8,#1,lsl #32
    orr x8,x8,#1
    sys_call
    cmn x0,#38
    b.ne nano_syscall_fail
    mov x8,#0
    mov x0,#0
    sys_call 1
    cmn x0,#38
    b.ne nano_syscall_fail
    mov x8,#2
    mov x0,#0
    sys_call 0x4e42 // no debe activar el retorno privado anterior
    cmn x0,#38
    b.ne nano_syscall_fail

    // 9. Leer un buffer en codigo RO.
    adr x1,nano_syscall_msg_code
    write_ok 18
    // 10. Copiar bytes originales al area RW de datos, escribir via SVC.
    adr x10,nano_syscall_msg_data
    add x11,x19,#32
    mov x12,#18
1:
    ldrb w7,[x10],#1
    strb w7,[x11],#1
    subs x12,x12,#1
    b.ne 1b
    add x1,x19,#32
    write_ok 18
    // 11. Buffer en pila, sin modificar marcador de la primera prueba.
    sub sp,sp,#64
    adr x10,nano_syscall_msg_stack
    mov x11,sp
    mov x12,#19
2:
    ldrb w7,[x10],#1
    strb w7,[x11],#1
    subs x12,x12,#1
    b.ne 2b
    mov x1,sp
    write_ok 19
    add sp,sp,#64
    mov x10,sp
    cmp x10,x25
    b.ne nano_syscall_fail

    // 12. Cero bytes: NULL permitido, ninguna lectura.
    mov x1,#0
    write_ok 0
    // 13..16. FD y longitud completos, sin truncar ni acceder a memoria.
    mov x1,x19
    write_error 2,1,9
    movz x0,#1,lsl #32
    orr x0,x0,#1
    mov x1,x19
    mov x2,#1
    mov x8,#1
    sys_call
    cmn x0,#9
    b.ne nano_syscall_fail
    mov x1,#0
    write_error 1,257,90
    mov x0,#1
    mov x1,#0
    mov x2,#-1
    mov x8,#1
    sys_call
    cmn x0,#90
    b.ne nano_syscall_fail

    // 17..26. Punteros invalidos, cruces de paginas y overflow.
    mov x1,#0
    write_error 1,1,14
    mov x1,x23
    write_error 1,1,14
    add x1,x22,#4096
    sub x1,x1,#2
    write_error 1,4,14
    add x1,x19,#4096
    sub x1,x1,#1
    write_error 1,2,14
    mov x1,x25
    write_error 1,1,14
    mov x1,x20
    write_error 1,8,14
    mov x1,x21
    write_error 1,4,14
    mov x1,x24
    write_error 1,8,14
    mov x1,#-2
    write_error 1,4,14
    mov x1,#1
    lsl x1,x1,#39
    write_error 1,1,14

    // 27. Exit con estado invalido debe retornar a EL0.
    mov x0,#256
    mov x8,#2
    sys_call
    cmn x0,#22
    b.ne nano_syscall_fail

    // 28. Esperar una IRQ real en EL0 y comparar ticks: info(ticks).
.global nano_syscall_wait
nano_syscall_wait:
    ldr x7,[x19,#16]
    cbz x7,nano_syscall_wait
    cmp x7,#1
    b.ne nano_syscall_fail
    mov x0,#1
    mov x8,#0
    sys_call
    cmp x0,x27
    b.le nano_syscall_fail
    // 29. Exit valido: ERET a continuacion EL1 fija; nunca vuelve aqui.
    mov x0,#42
    mov x8,#2
    sys_call
nano_syscall_fail:
    brk #0x4e45
    b nano_syscall_fail
.global nano_syscall_program_end
nano_syscall_program_end:
nano_syscall_msg_code:
    .ascii "USER stdout: code\n"
nano_syscall_msg_data:
    .ascii "USER stdout: data\n"
nano_syscall_msg_stack:
    .ascii "USER stdout: stack\n"

.balign 4096
.global nano_user_page_end
nano_user_page_end:
