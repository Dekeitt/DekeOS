"""Convertir el ELF construido por Zig en bytes de solo lectura del probe."""
from pathlib import Path
import sys


def main():
    source, output = map(Path, sys.argv[1:3])
    symbol = sys.argv[3] if len(sys.argv) == 4 else "nano_process_image"
    if symbol not in ("nano_process_image", "nano_shell_image", "nano_demo_image", "nano_ipc_image", "nano_desktop_image", "nano_gui_image", "nano_editor_image", "nano_calculator_image", "nano_explorer_image", "nano_storage_image"):
        raise ValueError("símbolo no permitido")
    data = source.read_bytes()
    if not data.startswith(b"\x7fELF\x02\x01\x01") or not 64 <= len(data) <= 128 * 1024:
        raise ValueError("ELF de aplicación inválido o demasiado grande")
    lines = [f'.section .rodata.{symbol},"a",%progbits', ".balign 16",
             f".global {symbol}", f"{symbol}:"]
    for i in range(0, len(data), 24):
        lines.append(".byte " + ",".join(str(byte) for byte in data[i:i+24]))
    lines += [f".global {symbol}_end", f"{symbol}_end:"]
    output.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
