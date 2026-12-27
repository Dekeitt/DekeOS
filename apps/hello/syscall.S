.section .text.nano_call,"ax",%progbits
.balign 4
.global nano_call
.type nano_call,%function
nano_call:
    mov x8,x0
    mov x0,x1
    mov x1,x2
    mov x2,x3
    svc #0
    ret
.global nano_jump
.type nano_jump,%function
nano_jump:
    br x0
