"""Convertir el ELF construido por Zig en bytes de solo lectura del probe."""
from pathlib import Path
import struct
import sys


def loadable(data):
    """Quitar la tabla de secciones y lo que ningún PT_LOAD referencia.

    El cargador solo usa cabecera ELF, cabeceras de programa y segmentos; las
    secciones y sus nombres solo ocupaban .rodata del kernel."""
    phoff, = struct.unpack_from("<Q", data, 32)
    phentsize, phnum = struct.unpack_from("<HH", data, 54)
    if phentsize != 56 or phoff + phnum * phentsize > len(data):
        raise ValueError("cabeceras de programa inválidas")
    end = phoff + phnum * phentsize
    for i in range(phnum):
        offset, _, _, filesz = struct.unpack_from("<QQQQ", data, phoff + i * phentsize + 8)
        if offset + filesz > len(data):
            raise ValueError("segmento fuera del ELF")
        if filesz:
            end = max(end, offset + filesz)
    result = bytearray(data[:end])
    struct.pack_into("<Q", result, 40, 0)  # e_shoff
    struct.pack_into("<HHH", result, 58, 0, 0, 0)  # e_shentsize, e_shnum, e_shstrndx
    return bytes(result)


def main():
    source, output = map(Path, sys.argv[1:3])
    symbol = sys.argv[3] if len(sys.argv) >= 4 else "nano_process_image"
    # Con «pages» EL0 ve estas páginas: enteras, sin nada ajeno detrás.
    pages = sys.argv[4:] == ["pages"]
    if len(sys.argv) > 4 and not pages:
        raise ValueError("opción no permitida")
    if symbol not in ("nano_process_image", "nano_shell_image", "nano_demo_image", "nano_ipc_image", "nano_desktop_image", "nano_gui_image", "nano_editor_image", "nano_calculator_image", "nano_explorer_image", "nano_storage_image"):
        raise ValueError("símbolo no permitido")
    data = source.read_bytes()
    if not data.startswith(b"\x7fELF\x02\x01\x01") or not 64 <= len(data) <= 128 * 1024:
        raise ValueError("ELF de aplicación inválido o demasiado grande")
    data = loadable(data)
    if pages:
        data = data.ljust(-(-len(data) // 4096) * 4096, b"\0")
    lines = [f'.section .rodata.{"pages." if pages else ""}{symbol},"a",%progbits',
             f".balign {4096 if pages else 16}",
             f".global {symbol}", f"{symbol}:"]
    for i in range(0, len(data), 24):
        lines.append(".byte " + ",".join(str(byte) for byte in data[i:i+24]))
    lines += [f".global {symbol}_end", f"{symbol}_end:"]
    output.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
