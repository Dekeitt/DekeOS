/* Parte del contexto SIMD/FP que el kernel nunca toca: q4-q31, FPCR y FPSR.
 * El kernel se compila sin NEON y su ensamblador solo usa q0-q3, que viajan en
 * el frame de excepción. x0 = fp.State (464 bytes, alineado a 16).
 */
.arch_extension fp
.arch_extension simd
.macro FP_REGISTERS op
    \op q4,q5,[x0,#16]
    \op q6,q7,[x0,#48]
    \op q8,q9,[x0,#80]
    \op q10,q11,[x0,#112]
    \op q12,q13,[x0,#144]
    \op q14,q15,[x0,#176]
    \op q16,q17,[x0,#208]
    \op q18,q19,[x0,#240]
    \op q20,q21,[x0,#272]
    \op q22,q23,[x0,#304]
    \op q24,q25,[x0,#336]
    \op q26,q27,[x0,#368]
    \op q28,q29,[x0,#400]
    \op q30,q31,[x0,#432]
.endm

.section .text.nano_fp_save,"ax",%progbits
.balign 4
.global nano_fp_save
.type nano_fp_save,%function
nano_fp_save:
    mrs x1,fpcr
    mrs x2,fpsr
    stp x1,x2,[x0]
    FP_REGISTERS stp
    ret
.size nano_fp_save,.-nano_fp_save

.section .text.nano_fp_load,"ax",%progbits
.balign 4
.global nano_fp_load
.type nano_fp_load,%function
nano_fp_load:
    ldp x1,x2,[x0]
    msr fpcr,x1
    msr fpsr,x2
    FP_REGISTERS ldp
    ret
.size nano_fp_load,.-nano_fp_load
