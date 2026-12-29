"""Persistencia real: dos arranques independientes, RO y FAT corrupta; disco temporal."""
import hashlib
import os
from pathlib import Path
import re
import select
import struct
import subprocess
import sys
import tempfile
import time
from make_fat16 import make, LARGE, PIECES, RO, read_files, NOTE_LBA, ORIGINAL, PERSISTED, WELCOME, SECTOR, FAT_SECTORS

SHORT=b"nota corta"
# Arranque, un sector de cada FAT y raíz; LARGE y PIECES caen cada uno en otro
# sector de FAT, que se lee en sus dos espejos.
MOUNT_LARGE=4+2+2


def command(kernel, memory, image, readonly=False):
    # Solo se utiliza con archivos regulares temporales creados por la prueba/demo.
    if not Path(image).is_file() or Path(image).is_symlink():
        raise ValueError("se necesita una imagen regular desechable")
    return ["qemu-system-aarch64","-machine","virt-8.2,virtualization=off,secure=off,gic-version=2","-cpu","cortex-a53",
            "-smp","1","-m",f"{memory}M","-nic","none","-display","none","-monitor","none","-serial","stdio","-no-reboot",
            "-global","virtio-mmio.force-legacy=false",
            "-drive",f"if=none,id=storage,format=raw,cache=writeback,readonly={'on' if readonly else 'off'},file={image}",
            "-device","virtio-blk-device,drive=storage","-kernel",kernel]


def boot(kernel,memory,image,mode):
    proc=subprocess.Popen(command(kernel,memory,image,mode=="readonly"),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,bufsize=0)
    transcript=bytearray()
    position=0
    def until(token):
        nonlocal position
        deadline=time.monotonic()+20
        while True:
            end=transcript.find(token,position)
            if end>=0:
                result=bytes(transcript[position:end+len(token)])
                position=end+len(token)
                return result
            if len(transcript)>262144 or time.monotonic()>=deadline:
                raise RuntimeError(f"timeout {mode} {token!r}")
            if select.select([proc.stdout],[],[],0.1)[0]:
                data=os.read(proc.stdout.fileno(),4096)
                if not data:
                    raise RuntimeError("QEMU terminó")
                transcript.extend(data)
                if b"BOOT ERROR" in transcript or b"FATAL EXCEPTION" in transcript:
                    raise RuntimeError("kernel error")
    def send(data):
        for byte in data:
            proc.stdin.write(bytes([byte]))
            proc.stdin.flush()
            time.sleep(0.018)
    def request(cmd,expected):
        send(cmd+b"\n")
        reply=until(b"disk> ")
        if expected not in reply:
            raise RuntimeError(f"{mode}: {cmd!r}: {reply!r} no contiene {expected!r}")
        return reply
    try:
        if mode=="corrupt":
            until(b"STORAGE: mount rejected=FatMirror")
            until(b"NANO_STORAGE_REJECT_OK")
        else:
            until(b"disk> ")
            assert b"STORAGE: FAT16 clusters=8123 files="+{"large":b"6","replace":b"6","after":b"8"}.get(mode,b"4") in transcript
            if mode=="write":
                request(b"probe",b"STORAGE USER OK")
                request(b"ls",b"/welcome.txt\n/note.txt\n/ro.txt\n/empty.txt\n")
                request(b"cat /welcome.txt",WELCOME)
                request(b"cat /note.txt",ORIGINAL)
                request(b"cat /empty.txt",b"\ndisk> ")
                request(b"cat /absent",b"ERR NOENTRY")
                request(b"put /ro.txt X",b"ERR ACCESS")
                request(b"put /welcome.txt X",b"ERR ACCESS")
                request(b"put /note.txt 12345678901234567",b"ERR NOSPACE")
                request(b"cat /note.txt",ORIGINAL)
                request(b"put /note.txt "+PERSISTED,b"SAVED")
                request(b"cat /note.txt",PERSISTED)
            elif mode=="reboot":
                request(b"cat /note.txt",PERSISTED)
                request(b"cat /welcome.txt",WELCOME)
            elif mode=="large":
                # Comparar la respuesta entera: ni un byte de más, de menos o repetido.
                for name,data in ((b"/large.txt",LARGE),(b"/pieces.txt",PIECES),(b"/large.txt",LARGE)):
                    reply=request(b"cat "+name,data[:64])
                    assert reply.endswith(data+b"\ndisk> ") and len(reply)<len(data)+64, name
                request(b"put /large.txt X",b"ERR ACCESS")
            elif mode=="replace":
                request(b"cp /large.txt /copy.txt",b"SAVED")
                request(b"cp /pieces.txt /large.txt",b"SAVED")
                request(b"save /note.txt "+SHORT,b"SAVED")
                request(b"save /new.x "+SHORT*3,b"SAVED")
                request(b"cat /note.txt",SHORT+b"\ndisk> ")
                request(b"ls",b"/pieces.txt\n/copy.txt\n/new.x\n")
                request(b"save /ninth X",b"ERR NOSPACE")
                request(b"save /ro.txt X",b"ERR ACCESS")
                request(b"save /bad.name X",b"ERR INVALID")
                request(b"cp /note.txt /note.txt",b"ERR BUSY")
                request(b"cat /note.txt",SHORT+b"\ndisk> ")
            elif mode=="after":
                for name,data in ((b"/copy.txt",LARGE),(b"/large.txt",PIECES),(b"/new.x",SHORT*3)):
                    assert request(b"cat "+name,data[:16]).endswith(data+b"\ndisk> "), name
            elif mode=="readonly":
                request(b"save /note.txt FAIL",b"ERR ACCESS")
                request(b"put /note.txt FAIL",b"ERR ACCESS")
                request(b"cat /note.txt",PERSISTED)
            send(b"exit\n")
            until(b"NANO_STORAGE_OK")
        until(b"NANO_STORAGE_TIMER_OK")
        start=re.search(rb"STORAGE: capacity=8192 ro=(\d+) initial=(\d+) free=(\d+)",transcript)
        end=re.search(rb"STORAGE: restored=(\d+) reads=(\d+) writes=(\d+) flushes=(\d+)",transcript)
        assert start and end and int(start[2])==int(start[3])+1==int(end[1])
        assert int(start[1])==int(mode=="readonly")
        if mode=="replace":
            # 128+24+1+1 sectores de datos, publicar cuatro y dos FLUSH por guardado;
            # el resto son las dos FAT al enlazar y al liberar.
            assert int(end[4])==8 and int(end[3])>=128+24+1+1+4, end[0]
        else:
            assert int(end[3])==int(end[4])==int(mode=="write")
        assert b"STORAGE: range_reject=2" in transcript
        if mode=="large":
            # 128 sectores en grupos de 7 y un grupo por cada tramo de tres.
            assert int(end[2])==MOUNT_LARGE+19+8+19, int(end[2])
        if mode!="corrupt":
            p=re.search(rb"STORAGE: isolated pages=(\d+) free=(\d+)",transcript)
            r=re.search(rb"STORAGE: process_reaped=(\d+) closed=0",transcript)
            assert p and r and int(p[1])==int(r[1]) and int(p[1])+int(p[2])==int(start[3])
        else:
            assert b"STORAGE: isolated" not in transcript
        print(f"STORAGE BOOT OK: {memory} MiB {mode}, reads={int(end[2])} writes={int(end[3])} flushes={int(end[4])}")
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
        text=transcript.decode("ascii",errors="replace")
        print(text if len(text)<20000 else text[:1500]+"\n[...]\n"+text[-1500:])


def smoke(kernel,memory):
    with tempfile.TemporaryDirectory(prefix="nano-storage-") as work:
        image=Path(work)/"fat.img"
        make(image)
        original=image.read_bytes()
        boot(kernel,memory,image,"write")
        expected=bytearray(original)
        off=NOTE_LBA*SECTOR
        expected[off:off+len(PERSISTED)]=PERSISTED
        assert image.read_bytes()==expected, "se modificaron bytes fuera de note.txt"
        boot(kernel,memory,image,"reboot")
        assert image.read_bytes()==expected
        boot(kernel,memory,image,"readonly")
        assert image.read_bytes()==expected
        large=Path(work)/"large.img"
        make(large,large=True)
        before=large.read_bytes()
        boot(kernel,memory,large,"large")
        assert large.read_bytes()==before
        boot(kernel,memory,large,"replace")
        written=large.read_bytes()
        assert read_files(written)=={"WELCOME TXT":WELCOME,"NOTE    TXT":SHORT,"RO      TXT":RO,"EMPTY   TXT":b"",
                                     "LARGE   TXT":PIECES,"PIECES  TXT":PIECES,"COPY    TXT":LARGE,"NEW     X  ":SHORT*3}
        boot(kernel,memory,large,"after")
        assert large.read_bytes()==written
        corrupt=Path(work)/"corrupt.img"
        make(corrupt)
        broken=bytearray(corrupt.read_bytes())
        struct.pack_into("<H",broken,(1+FAT_SECTORS)*SECTOR+4,0xffff)
        corrupt.write_bytes(broken)
        boot(kernel,memory,corrupt,"corrupt")
        assert corrupt.read_bytes()==broken
        print(f"STORAGE OK: {memory} MiB, persistencia tras reinicio, 64 KiB, reemplazo y creación, RO, FAT corrupta rechazada, "
              f"único sector {NOTE_LBA}, SHA256={hashlib.sha256(expected).hexdigest()}")


if __name__=="__main__":
    smoke(sys.argv[1],sys.argv[2])
