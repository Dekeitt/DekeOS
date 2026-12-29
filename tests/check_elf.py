"""Valida el contrato de carga del ELF; no requiere QEMU ni readelf."""
import pathlib
import struct
import sys

RAM_START = 0x40000000
RAM_END = 0x42000000
KERNEL_START = 0x40100000
LOW_START = 0x40010000  # nano-persistent-low.elf

def check(raw: bytes, base: int = KERNEL_START) -> None:
    def require(condition: bool, message: str) -> None:
        if not condition:
            raise ValueError(message)

    require(len(raw) >= 64, "cabecera ELF truncada")
    ident, kind, machine, version, entry, phoff, _, _, ehsize, phentsize, phnum, *_ = (
        struct.unpack_from("<16sHHIQQQIHHHHHH", raw)
    )
    require(ident[:7] == b"\x7fELF\x02\x01\x01", "no es ELF64 little-endian v1")
    require(kind == 2 and machine == 183 and version == 1, "no es ET_EXEC AArch64")
    require(ehsize == 64 and phentsize == 56 and phnum > 0, "tabla de segmentos inválida")
    require(phoff + phentsize * phnum <= len(raw), "tabla de segmentos truncada")

    loads = []
    for i in range(phnum):
        typ, flags, offset, vaddr, paddr, filesz, memsz, align = struct.unpack_from(
            "<IIQQQQQQ", raw, phoff + i * phentsize
        )
        require(typ not in (2, 3), "PT_DYNAMIC/PT_INTERP no permitido")
        if typ != 1 or memsz == 0:
            continue
        require(filesz <= memsz and offset + filesz <= len(raw), "segmento truncado")
        require(vaddr == paddr, "se requiere carga física idéntica a la virtual")
        require(base <= paddr < paddr + memsz <= RAM_END, "segmento fuera de RAM")
        require(not (flags & 1 and flags & 2), "segmento escribible y ejecutable")
        require(align in (0, 1) or (align & (align - 1) == 0 and vaddr % align == offset % align),
                "alineación ELF inválida")
        loads.append((flags, paddr, memsz, filesz))

    require(bool(loads), "sin segmentos PT_LOAD")
    require(entry == base, "punto de entrada inesperado")
    require(any(flags & 1 and start <= entry < start + filesz
                for flags, start, _, filesz in loads), "entrada fuera de código cargado")
    require(any(flags & 2 and memsz - filesz >= 12 * 1024
                for flags, _, memsz, filesz in loads), "pila/BSS no reservadas en memoria")
    # La cadena de llamadas más larga del escritorio persistente suma 8,5 KiB.
    shoff, = struct.unpack_from("<Q", raw, 40)
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", raw, 58)
    sections = [struct.unpack_from("<IIQQQQ", raw, shoff + i * shentsize) for i in range(shnum)]
    names = sections[shstrndx][4]
    stacks = [size for name, kind, _, _, _, size in sections
              if kind == 8 and raw[names + name:].startswith(b".stack\0")]
    require(len(stacks) == 1 and stacks[0] >= 12 * 1024, "pila de arranque menor de 12 KiB")
    ordered = sorted((start, start + size) for _, start, size, _ in loads)
    require(all(start % 4096 == 0 for start, _ in ordered), "PT_LOAD no alineado a página")
    require(all((end + 4095) // 4096 * 4096 <= next_start
                for (_, end), (next_start, _) in zip(ordered, ordered[1:])),
            "segmentos de carga comparten página")

    print(f"ELF OK: AArch64, entry=0x{entry:08x}, archivo={len(raw)} bytes, "
          f"memoria PT_LOAD={sum(size for _, _, size, _ in loads)} bytes")

if __name__ == "__main__":
    try:
        check(pathlib.Path(sys.argv[1]).read_bytes(), LOW_START if sys.argv[2:] == ["low"] else KERNEL_START)
    except (OSError, ValueError, struct.error) as error:
        raise SystemExit(f"ELF ERROR: {error}") from error
