/* Puente acotado EL1h -> EL0t. No es ABI de aplicaciones.
 * x0=entry, x1=SP_EL0, x2..x7=seis argumentos del programa de prueba.
 * Guardar estado callee-saved de boot (incluye q8-q15 completos), FP y SP_EL0.
 * Preservar el SP_EL1: los vectores 8/9 salvan frame sobre este stack.
 */
.section .text.user_bridge,"ax",%progbits
.balign 4
.global nano_enter_user
.type nano_enter_user,%function
nano_enter_user:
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
.balign 4096
.global nano_user_page_end
nano_user_page_end:
