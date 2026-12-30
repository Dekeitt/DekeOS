"""Crea discos de dekeOS y saca o mete sus notas.

    python3 tools/disk.py new disco.img
    python3 tools/disk.py list disco.img
    python3 tools/disk.py get disco.img 1 > nota.txt
    python3 tools/disk.py put disco.img 1 < nota.txt
    python3 tools/disk.py rom disco.img 1 TITULO < juego.ch8    # programa de CHIP-8
"""
from pathlib import Path
import struct
import sys

SECTOR, NOTES, CAPACITY = 512, 8, 4096
BYTES = (8 + NOTES * 2 * 8) * SECTOR
NOTE = struct.Struct("<IHH16s")
WELCOME = (b"Bienvenido a dekeOS\n\nEscribe: se guarda solo.\nTab cambia de ventana.\n"
           b"Arrastra las ventanas por\nsu titulo.\n\n")
TABLE = []
for n in range(256):
    for _ in range(8):
        n = n >> 1 ^ (0x82F63B78 if n & 1 else 0)
    TABLE.append(n)


def crc32c(data):
    c = 0xFFFFFFFF
    for b in data:
        c = c >> 8 ^ TABLE[(c ^ b) & 255]
    return c ^ 0xFFFFFFFF


def seal(session, serial):
    body = struct.pack("<I", serial) + session[8:]
    return struct.pack("<I", crc32c(session[8:]) ^ serial ^ 0x64656B65) + body


def sessions(image):
    """(serie, copia, sector) de las copias válidas, de la más antigua a la vigente."""
    found = []
    for copy in range(2):
        s = image[copy * SECTOR:(copy + 1) * SECTOR]
        serial = struct.unpack_from("<I", s, 4)[0]
        if len(s) == SECTOR and seal(s, serial) == s:
            found.append((serial, copy, s))
    if len(found) == 2 and (found[1][0] - found[0][0]) & 0xFFFFFFFF >= 1 << 31:
        found.reverse()
    return found


def place(note, slot):
    return (8 + (note * 2 + (slot & 1)) * 8) * SECTOR


def read(image, note):
    found = sessions(image)
    if not found:
        raise ValueError("no es un disco de dekeOS")
    crc, size, slot, _ = NOTE.unpack_from(found[-1][2], 8 + note * NOTE.size)
    text = bytes(image[place(note, slot):][:size])
    if size and crc32c(text) != crc:
        raise ValueError(f"la nota {note + 1} está dañada")
    return text


def write(image, note, text):
    """Mismo orden que el sistema: la nota en el hueco libre y luego la sesión."""
    if len(text) > CAPACITY:
        raise ValueError(f"una nota tiene como máximo {CAPACITY} bytes")
    serial, _, session = sessions(image)[-1]
    session = bytearray(session)
    slot = NOTE.unpack_from(session, 8 + note * NOTE.size)[2] ^ 1
    image[place(note, slot):place(note, slot) + len(text)] = text
    title = text[:16].split(b"\n")[0].split(b"\0")[0]
    NOTE.pack_into(session, 8 + note * NOTE.size, crc32c(text), len(text), slot, title)
    serial = serial + 1 & 0xFFFFFFFF
    image[(serial & 1) * SECTOR:((serial & 1) + 1) * SECTOR] = seal(bytes(session), serial)


def program(rom, title="CHIP-8"):
    """Un programa de CHIP-8 como nota: hexadecimal, con el título en un comentario."""
    text = f"# {title}\n".encode() + b"\n".join(rom[i:i + 13].hex().encode() for i in range(0, len(rom), 13))
    if len(text) > CAPACITY:
        text = f"# {title}\n{rom.hex()}".encode()
    if len(text) > CAPACITY:
        raise ValueError(f"el programa ocupa {len(rom)} bytes y en una nota caben unos {CAPACITY // 2 - 20}")
    return text


def new(text=WELCOME):
    image = bytearray(BYTES)
    image[:SECTOR] = seal(bytes(SECTOR), 0)
    write(image, 0, text)
    return image


def main(arguments):
    action, path = arguments[:2]
    path = Path(path)
    if action == "new":
        with path.open("xb") as f:  # nunca encima de algo que ya existe
            f.write(new())
        return
    image = bytearray(path.read_bytes())
    if action == "list":
        for n in range(NOTES):
            text = read(image, n)
            print(n + 1, len(text), text.split(b"\n")[0].decode(errors="replace"))
        return
    note = int(arguments[2]) - 1
    if not 0 <= note < NOTES:
        raise ValueError("las notas van de 1 a 8")
    if action == "get":
        sys.stdout.buffer.write(read(image, note))
    elif action == "put":
        read(image, note)
        write(image, note, sys.stdin.buffer.read())
        path.write_bytes(image)
    elif action == "rom":
        read(image, note)
        write(image, note, program(sys.stdin.buffer.read(), *arguments[3:4]))
        path.write_bytes(image)
    else:
        raise ValueError(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (ValueError, OSError) as error:
        sys.exit(str(error))
