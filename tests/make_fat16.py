"""Generar un FAT16 superfloppy de prueba, sin mkfs ni dispositivos físicos.
Crea solo un archivo nuevo (xb), nunca sobrescribe ruta existente.
"""
from pathlib import Path
import struct
import sys

SECTOR = 512
TOTAL = 8192
FAT_SECTORS = 32
ROOT = 65
DATA = 69
NOTE_LBA = DATA + 7 - 2
ORIGINAL = b"ORIGINAL NOTE   "
PERSISTED = b"NANOOS PERSISTS!"
WELCOME = (b"NanoOS FAT16 fragmented storage demo.\n" * 24)[:700]
RO = b"READONLY"
# Opcionales: 64 KiB seguidos (cruza de sector de FAT) y ocho tramos de tres clústeres.
LARGE = b"".join(b"%07x\n" % i for i in range(0x2000))
LARGE_CHAIN = list(range(200, 328))
PIECES = LARGE[::-1][:24*SECTOR-7]
PIECES_CHAIN = [1000-10*run+i for run in range(8) for i in range(3)]


def make(path, large=False):
    disk = bytearray(TOTAL*SECTOR)
    # BPB / EBPB FAT16 (sin tabla de particiones ni código de arranque real).
    disk[0:3] = b"\xeb\x3c\x90"
    disk[3:11] = b"NANOOS  "
    struct.pack_into("<HBHBHHBHHHII",disk,11,512,1,1,2,64,TOTAL,0xf8,FAT_SECTORS,32,64,0,0)
    disk[36:62] = b"\x80\x00\x29" + struct.pack("<I",0x4e414e4f) + b"NANO TEST  " + b"FAT16   "
    disk[510:512] = b"\x55\xaa"
    for first in (1,1+FAT_SECTORS):
        for cluster,nxt in ((0,0xfff8),(1,0xffff),(2,9),(9,0xffff),(5,0xffff),(7,0xffff)):
            struct.pack_into("<H",disk,first*SECTOR+2*cluster,nxt)
    def entry(i,name,attr,c,size):
        offset = ROOT*SECTOR+i*32
        disk[offset:offset+11]=name
        disk[offset+11]=attr
        struct.pack_into("<H",disk,offset+26,c)
        struct.pack_into("<I",disk,offset+28,size)
    entry(0,b"WELCOME TXT",0x20,2,len(WELCOME))
    entry(1,b"NOTE    TXT",0x20,7,len(ORIGINAL))
    entry(2,b"RO      TXT",0x01,5,len(RO))
    entry(3,b"EMPTY   TXT",0x20,0,0)
    disk[DATA*SECTOR:DATA*SECTOR+512]=WELCOME[:512]
    off=(DATA+7)*SECTOR
    disk[off:off+len(WELCOME[512:])]=WELCOME[512:]
    off=NOTE_LBA*SECTOR
    disk[off:off+SECTOR]=bytes([0xa5])*SECTOR
    disk[off:off+len(ORIGINAL)]=ORIGINAL
    off=(DATA+3)*SECTOR
    disk[off:off+len(RO)]=RO
    if large:
        for slot,name,data,chain in ((4,b"LARGE   TXT",LARGE,LARGE_CHAIN),(5,b"PIECES  TXT",PIECES,PIECES_CHAIN)):
            entry(slot,name,0x20,chain[0],len(data))
            for i,cluster in enumerate(chain):
                for first in (1,1+FAT_SECTORS):
                    struct.pack_into("<H",disk,first*SECTOR+2*cluster,(chain[i+1:]+[0xffff])[0])
                part=data[i*SECTOR:(i+1)*SECTOR]
                disk[(DATA+cluster-2)*SECTOR:(DATA+cluster-2)*SECTOR+len(part)]=part
    with Path(path).open("xb") as f:
        f.write(disk)


if __name__=="__main__":
    if len(sys.argv)!=2:
        raise SystemExit("uso: python3 tests/make_fat16.py NUEVO_ARCHIVO.img")
    make(sys.argv[1])
