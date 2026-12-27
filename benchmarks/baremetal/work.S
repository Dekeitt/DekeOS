.text
.global work
.type work,%function
work:
    movz x1,#0x7f2d
    movk x1,#0x4c95,lsl #16
    movk x1,#0xf42d,lsl #32
    movk x1,#0x5851,lsl #48
    movz w2,#0x86a0
    movk w2,#1,lsl #16
1:  mul x0,x0,x1
    add x0,x0,#1
    subs w2,w2,#1
    b.ne 1b
    ret
