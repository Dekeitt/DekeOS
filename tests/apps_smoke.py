"""QMP: ventanas en mosaico de tres clientes ELF, IPC, VFS y fallo aislado."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import select
import socket
import subprocess
import sys
import tempfile
import time
from gfx_smoke import WIDTH, HEIGHT, ppm, png
from desktop_smoke import key, move, click

# Datos de glifos del contrato visual; el oráculo pinta píxel a píxel,
# no usa el rasterizador, lotes, clipping ni composición del invitado.
FONT = {
    'A': (14,17,17,31,17,17,17),
    'B': (30,17,17,30,17,17,30),
    'C': (14,17,16,16,16,17,14),
    'D': (30,17,17,17,17,17,30),
    'E': (31,16,16,30,16,16,31),
    'F': (31,16,16,30,16,16,16),
    'G': (14,17,16,23,17,17,14),
    'H': (17,17,17,31,17,17,17),
    'I': (31,4,4,4,4,4,31),
    'J': (7,2,2,2,18,18,12),
    'K': (17,18,20,24,20,18,17),
    'L': (16,16,16,16,16,16,31),
    'M': (17,27,21,21,17,17,17),
    'N': (17,25,25,21,19,19,17),
    'O': (14,17,17,17,17,17,14),
    'P': (30,17,17,30,16,16,16),
    'Q': (14,17,17,17,21,18,13),
    'R': (30,17,17,30,20,18,17),
    'S': (15,16,16,14,1,1,30),
    'T': (31,4,4,4,4,4,4),
    'U': (17,17,17,17,17,17,14),
    'V': (17,17,17,17,17,10,4),
    'W': (17,17,17,21,21,27,17),
    'X': (17,17,10,4,10,17,17),
    'Y': (17,17,10,4,4,4,4),
    'Z': (31,1,2,4,8,16,31),
    '0': (14,17,19,21,25,17,14),
    '1': (4,12,4,4,4,4,14),
    '2': (14,17,1,2,4,8,31),
    '3': (30,1,1,14,1,1,30),
    '4': (2,6,10,18,31,2,2),
    '5': (31,16,16,30,1,1,30),
    '6': (14,16,16,30,17,17,14),
    '7': (31,1,2,4,8,8,8),
    '8': (14,17,17,14,17,17,14),
    '9': (14,17,17,15,1,1,14),
    '+': (0,4,4,31,4,4,0),
    '-': (0,0,0,31,0,0,0),
    '*': (0,21,14,31,14,21,0),
    '/': (1,1,2,4,8,16,16),
    '=': (0,0,31,0,31,0,0),
    '.': (0,0,0,0,0,12,12),
    ',': (0,0,0,0,0,12,8),
    '>': (16,8,4,2,4,8,16),
    ':': (0,12,12,0,12,12,0),
    ' ': (0,0,0,0,0,0,0),
}
PANELS = [(8,32,159,198), (177,32,135,94), (177,136,135,94)]
# Primera fila, separación, raya y fila de estado, desde lo alto de cada ventana.
ROWS = [(27,11,181,188), (32,18,65,72), (32,18,65,72)]
TITLES = ["EDITOR", "CALC", "FILES"]
ACCENTS = [0x41c7b1, 0x91a7ff, 0xe8b96c]


def expected(editor, calc, files, focus, cursor, lost=False, editor_lost=False, caret=None):
    # Cada ventana: sus filas de texto y, la última, la de estado.
    data = bytearray(WIDTH*HEIGHT*3)
    def fill(x,y,w,h,color):
        pixel = color.to_bytes(3,"big")
        for yy in range(max(y,0),min(y+h,HEIGHT)):
            for xx in range(max(x,0),min(x+w,WIDTH)):
                pos = (yy*WIDTH+xx)*3
                data[pos:pos+3] = pixel

    def text(x,y,chars,scale,color,width):
        for i,c in enumerate(chars):
            px = x+i*6*scale
            if px+5*scale>x+width:
                break
            for row,bits in enumerate(FONT.get(c.upper(),(14,17,1,6,4,0,4))):
                for col in range(5):
                    if bits & 1<<(4-col):
                        fill(px+col*scale,y+row*scale,scale,scale,color)

    fill(0,0,WIDTH,HEIGHT,0x0b1725)
    fill(0,0,WIDTH,24,0x203248)
    text(8,5,"NANOOS",2,0xf3f6fa,120)
    text(236,8,"TAB / ESC",1,0x9caec2,80)
    for i,((x,y,w,h),lines) in enumerate(zip(PANELS,(editor,calc,files))):
        focused = focus==i and not (i==1 and lost) and not (i==0 and editor_lost)
        fill(x,y,w,h,0x445568)
        fill(x+1,y+1,w-2,h-2,0x152334)
        fill(x+1,y+1,w-2,22,ACCENTS[i] if focused else 0x33465a)
        text(x+8,y+5,TITLES[i],2,0x102032 if focused else 0xf3f6fa,w-16)
        top,step,rule,status=ROWS[i]
        fill(x+8,y+rule,w-16,1,0x33465a)
        for row,line in enumerate(lines[:-1]):
            text(x+8,y+top+row*step,line,1,0xf3f6fa,w-16)
        text(x+8,y+status,lines[-1],1,0x9caec2,w-16)
        if i==0 and caret:
            fill(x+8+caret[1]*6,y+top+8+caret[0]*step,5,2,0xffd166)
    x,y=cursor
    fill(x,y,2,10,0xf3f6fa)
    fill(x+2,y+2,2,6,0xf3f6fa)
    fill(x+4,y+4,4,2,0xf3f6fa)
    return bytes(data)


def phases():
    editor=["","","F2 SAVE / BACKSPACE"]
    calc=["0","","C CLEAR"]
    files=["> WELCOME.TXT","","F5 REFRESH / ENTER"]
    focus=0
    cursor=(4,26)
    lost=False
    def state():
        return expected(editor,calc,files,focus,cursor,lost)
    yield None,state()
    editor[0]="H"
    yield "h",state()
    editor[0]="HI"
    yield "i",state()
    editor[2]="SAVED NOTE.TXT"
    yield "f2",state()
    focus=1
    yield "tab",state()
    calc[0]="2"
    yield "2",state()
    calc[1]="2 +"
    yield "kp_add",state()
    calc[0]="3"
    yield "3",state()
    calc[:2]=["5","RESULT"]
    yield "ret",state()
    focus=2
    yield "tab",state()
    files[1]="  NOTE.TXT"
    yield "f5",state()
    files[:2]=["  WELCOME.TXT","> NOTE.TXT"]
    yield "down",state()
    files[:]=["NOTE.TXT","HI","F5 BACK TO FILES"]
    yield "ret",state()
    focus=0
    yield "tab",state()
    focus=1
    yield "tab",state()
    lost=True
    calc[:]=["CLIENT LOST","",""]
    yield "f10",state()
    focus=2
    yield "tab",state()
    cursor=(24,52)
    yield "move",state()
    focus=0
    yield "click",state()
    editor[:]=["H","","F2 SAVE / BACKSPACE"]
    yield "backspace",state()


def smoke(image,memory):
    with tempfile.TemporaryDirectory(prefix="nano-apps-") as work:
        qmp=str(Path(work)/"qmp.sock")
        cmd=["qemu-system-aarch64","-machine","virt-8.2,virtualization=off,secure=off,gic-version=2","-cpu","cortex-a53",
             "-smp","1","-m",f"{memory}M","-nic","none","-global","virtio-mmio.force-legacy=false",
             "-device","virtio-gpu-device","-device","virtio-keyboard-device","-device","virtio-mouse-device",
             "-display","none","-monitor","none","-qmp",f"unix:{qmp},server=on,wait=off",
             "-serial","stdio","-no-reboot","-append","log","-kernel",image]
        proc=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,bufsize=0)
        output=bytearray()
        def until(pattern):
            deadline=time.monotonic()+20
            while True:
                match=re.search(pattern,output)
                if match:
                    return match
                if time.monotonic()>=deadline or len(output)>65536:
                    raise RuntimeError(f"timeout {pattern!r}")
                if select.select([proc.stdout],[],[],0.1)[0]:
                    data=os.read(proc.stdout.fileno(),4096)
                    if not data:
                        raise RuntimeError("QEMU ended")
                    output.extend(data)
                    if b"BOOT ERROR" in output or b"FATAL EXCEPTION" in output:
                        raise RuntimeError("kernel error")
        try:
            until(rb"APPS: frame=1 rect=")
            with socket.socket(socket.AF_UNIX) as sock:
                sock.settimeout(8)
                sock.connect(qmp)
                with sock.makefile("rwb") as stream:
                    assert "QMP" in json.loads(stream.readline())
                    def execute(name,args=None):
                        message={"execute":name}
                        if args:
                            message["arguments"]=args
                        stream.write(json.dumps(message).encode()+b"\n")
                        stream.flush()
                        while True:
                            result=json.loads(stream.readline())
                            if "error" in result:
                                raise RuntimeError(result)
                            if "return" in result:
                                return result["return"]
                    def send(events):
                        execute("input-send-event",{"events":events})
                    execute("qmp_capabilities")
                    previous=None
                    for phase,(action,reference) in enumerate(phases(),1):
                        if action=="move":
                            send(move(20,26))
                        elif action=="click":
                            send(click(True))
                            send(click(False))
                        elif action:
                            send(key(action,True))
                            send(key(action,False))
                        rect=until(rb"APPS: frame="+str(phase).encode()+rb" rect=(\d+),(\d+),(\d+),(\d+) bytes=(\d+)\r?\n")
                        x,y,w,h,transferred=map(int,rect.groups())
                        assert 0<=x<WIDTH and 0<=y<HEIGHT and 0<w<=WIDTH-x and 0<h<=HEIGHT-y
                        assert transferred==4*w*h
                        if phase==1:
                            assert transferred==307200
                        else:
                            assert transferred<307200
                        path=str(Path(work)/f"frame{phase}.ppm")
                        for _ in range(10):
                            execute("screendump",{"filename":path})
                            data=ppm(path)
                            if data==reference:
                                break
                            time.sleep(0.1)
                        else:
                            i=next(i for i,(a,b) in enumerate(zip(data,reference)) if a!=b)//3
                            raise RuntimeError(f"phase {phase}, action {action}: first pixel difference {(i%WIDTH,i//WIDTH)} actual={data[3*i:3*i+3].hex()} expected={reference[3*i:3*i+3].hex()}")
                        if previous is not None:
                            changed=0
                            for i in range(WIDTH*HEIGHT):
                                if previous[3*i:3*i+3]!=data[3*i:3*i+3]:
                                    assert x<=i%WIDTH<x+w and y<=i//WIDTH<y+h
                                    changed+=1
                            assert changed>0
                        previous=data
                        print(f"APPS SCREEN {phase}: {WIDTH}x{HEIGHT}, bytes={transferred}, sha256={hashlib.sha256(data).hexdigest()}")
                        if phase==13 and memory=="32":
                            print("APPS_PNG_BASE64: "+base64.b64encode(png(data)).decode("ascii"))
                    send(key("esc",True))
                    until(rb"NANO_APPS_TIMER_OK")
            start=until(rb"APPS: dma_pages=9 initial=(\d+)")
            private=until(rb"APPS: contexts=4 private_pages=(\d+) mailbox=(\d+) free=(\d+)")
            summary=until(rb"APPS: private_restored=(\d+) messages=(\d+) blocked=(\d+) switches=(\d+) preemptions=(\d+) denied=(\d+) bad_ptr=(\d+) faults=(\d+) files=(\d+)")
            restored=until(rb"APPS: restored=(\d+)\r?\n")
            assert int(start[1])==int(restored[1])
            assert int(start[1])==int(private[1])+9+int(private[3])
            assert int(summary[1])==int(private[3])+int(private[1])
            assert (int(summary[2]),int(summary[6]),int(summary[7]),int(summary[8]),int(summary[9]))==(28,14,6,1,2),summary.groups()
            assert int(summary[3])>=4 and int(summary[5])>=1
            fault=until(rb"APPS: reap id=3 frames=(\d+) closed=0 dropped=0 esr=0x([0-9a-f]+) far=0x0*a000000")
            esr=int(fault[2],16)
            assert esr>>26&0x3f==0x24 and esr&0x3f==15 and esr&0x40==0
            for ident in (1,2,4):
                assert re.search(rb"APPS: reap id="+str(ident).encode()+rb" frames=\d+ closed=0 dropped=0 exit=0",output)
            print(f"APPS OK: {memory} MiB, 20 capturas exactas, 28 mensajes, 1 fallo aislado, {int(private[1])+9} páginas recuperadas")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            print(output.decode("ascii",errors="replace"))

if __name__=="__main__":
    smoke(sys.argv[1],sys.argv[2])
