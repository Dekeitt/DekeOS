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




def saved_note(image, data):
    """Imagen exacta tras guardar `data` en NOTE.TXT, según el ADR 0032: datos en el
    hueco más grande, dos FAT, entrada de directorio y clústeres viejos libres."""
    disk=bytearray(image)
    clusters=range(2,TOTAL-DATA+2)
    get=lambda c: struct.unpack_from("<H",disk,SECTOR+2*c)[0]
    def put(c,value):
        for first in (1,1+FAT_SECTORS): struct.pack_into("<H",disk,first*SECTOR+2*c,value)
    offset=next(o for o in range(ROOT*SECTOR,DATA*SECTOR,32) if disk[o:o+11]==b"NOTE    TXT")
    holes,start=[],None
    for c in [*clusters,clusters.stop]:
        free=c<clusters.stop and get(c)==0
        if free and start is None: start=c
        if not free and start is not None:
            holes.append((c-start,-start))
            start=None
    count=(len(data)+SECTOR-1)//SECTOR
    size,first=max(holes)
    assert size>=count
    chain=list(range(-first,-first+count))
    old=[]
    cluster=struct.unpack_from("<H",disk,offset+26)[0]
    while 2<=cluster<0xfff8:
        old.append(cluster)
        cluster=get(cluster)
    for c,value in zip(chain,chain[1:]+[0xffff]): put(c,value)
    for c in old: put(c,0)
    begin=(DATA+chain[0]-2)*SECTOR if chain else 0
    disk[begin:begin+count*SECTOR]=data.ljust(count*SECTOR,b"\0")
    struct.pack_into("<HI",disk,offset+26,chain[0] if chain else 0,len(data))
    return bytes(disk)


def read_files(image):
    """Lector independiente del kernel: {nombre: datos}. Exige espejos iguales y que
    la FAT no marque ningún clúster que no sea de un archivo."""
    le=lambda off: struct.unpack_from("<H",image,off)[0]
    assert image[SECTOR:(1+FAT_SECTORS)*SECTOR]==image[(1+FAT_SECTORS)*SECTOR:ROOT*SECTOR]
    files,owned={},set()
    for off in range(ROOT*SECTOR,DATA*SECTOR,32):
        if image[off]==0: break
        if image[off]==0xe5: continue
        cluster,size=struct.unpack_from("<HI",image,off+26)
        data=b""
        while len(data)<size:
            assert 2<=cluster<TOTAL-DATA+2 and cluster not in owned
            owned.add(cluster)
            data+=image[(DATA+cluster-2)*SECTOR:(DATA+cluster-1)*SECTOR]
            cluster=le(SECTOR+2*cluster)
        assert cluster>=0xfff8 if size else cluster==0
        name=image[off:off+11].decode("ascii")
        assert name not in files
        files[name]=data[:size]
    assert owned=={c for c in range(2,TOTAL-DATA+2) if le(SECTOR+2*c)}
    return files


if __name__=="__main__":
    if len(sys.argv)!=2:
        raise SystemExit("uso: python3 tests/make_fat16.py NUEVO_ARCHIVO.img")
    make(sys.argv[1])
