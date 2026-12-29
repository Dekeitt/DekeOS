; 16-bit COM application. DOS version via INT 21h; BIOS serial output.
bits 16
org 100h
start:
    mov ax, 30h << 8
    int 21h
    push ax
    xor dx, dx
    mov ax, 00e3h ; COM1, 9600 baud, 8N1
    int 14h
    mov si, version
    call puts
    pop ax
    push ax
    xor ah, ah
    call number
    mov al, ' '
    call putc
    pop ax
    mov al, ah
    xor ah, ah
    call number
    call newline
    mov si, cpu_begin
    call puts
    mov ax, 1
    mov bp, 100
    mov bx, 13
.outer:
    mov cx, 10000
.inner:
    mul bx
    add ax, 17
    and ax, 1023
    loop .inner
    dec bp
    jnz .outer
    push ax
    mov si, cpu_result
    call puts
    pop ax
    call number
    call newline
    mov si, mem_begin
    call puts
    xor bp, bp
    mov bx, 1
.round:
    xor di, di
    mov cx, 256
    mov ax, bp
.fill:
    mov [cells+di], ax
    inc ax
    add di, 2
    loop .fill
    xor di, di
    mov cx, 256
.sum:
    mov ax, bx
    shl bx, 1
    add bx, ax
    add bx, [cells+di]
    and bx, 1023
    add di, 2
    loop .sum
    inc bp
    cmp bp, 127
    jne .round
    mov si, mem_result
    call puts
    mov ax, bx
    call number
    call newline
    mov si, file_begin
    call puts
    xor di, di
    mov cx, 512
.file_fill:
    mov ax, di
    and ax, 127
    mov [filebuf+di], al
    inc di
    loop .file_fill
    mov ah, 3ch
    xor cx,cx
    mov dx, filename
    int 21h
    jc fail
    mov bx, ax
    mov ah, 40h
    mov cx, 512
    mov dx, filebuf
    int 21h
    jc fail
    cmp ax, 512
    jne fail
    mov ah, 3eh
    int 21h
    jc fail
    mov ax, 3d00h
    mov dx, filename
    int 21h
    jc fail
    mov bx, ax
    mov ah, 3fh
    mov cx, 512
    mov dx, filegot
    int 21h
    jc fail
    cmp ax, 512
    jne fail
    mov ah, 3eh
    int 21h
    jc fail
    push ds
    pop es
    cld
    mov si,filebuf
    mov di,filegot
    mov cx,512
    repe cmpsb
    jne fail
    mov ah,41h
    mov dx,filename
    int 21h
    jc fail
    mov si,file_result
    call puts
    mov dx, 0f4h ; explicit QEMU isa-debug-exit after valid result
    mov al, 10h
    out dx, al
    mov ax, 4c00h
    int 21h

fail:
    mov ax,4c02h
    int 21h

putc:
    pusha
    xor dx, dx
    mov ah, 1
    int 14h
    popa
    ret
puts:
    lodsb
    test al, al
    jz .done
    call putc
    jmp puts
.done:
    ret
newline:
    mov al, 13
    call putc
    mov al, 10
    jmp putc
number:
    xor cx,cx
    mov bx,10
.divide:
    xor dx,dx
    div bx
    push dx
    inc cx
    test ax,ax
    jnz .divide
.emit:
    pop ax
    add al,'0'
    call putc
    loop .emit
    ret
version db 'HIST DOS ',0
cpu_begin db 'HIST BEGIN CPU',13,10,0
cpu_result db 'HIST CPU ',0
mem_begin db 'HIST BEGIN MEM',13,10,0
mem_result db 'HIST MEM ',0
file_begin db 'HIST BEGIN FILE',13,10,0
file_result db 'HIST FILE 512',13,10,0
filename db 'NBFILE.DAT',0
cells times 256 dw 0
filebuf times 512 db 0
filegot times 512 db 0
