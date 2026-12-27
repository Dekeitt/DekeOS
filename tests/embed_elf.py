"""Convertir el ELF construido por Zig en bytes de solo lectura del probe."""
from pathlib import Path
import sys


def main():
    source, output = map(Path, sys.argv[1:])
    data = source.read_bytes()
    if not data.startswith(b"\x7fELF\x02\x01\x01") or not 64 <= len(data) <= 128 * 1024:
        raise ValueError("ELF de aplicación inválido o demasiado grande")
    lines = ['.section .rodata.process_image,"a",%progbits', ".balign 8",
             ".global nano_process_image", "nano_process_image:"]
    for i in range(0, len(data), 24):
        lines.append(".byte " + ",".join(str(byte) for byte in data[i:i+24]))
    lines += [".global nano_process_image_end", "nano_process_image_end:"]
    output.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
