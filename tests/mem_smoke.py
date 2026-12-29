"""Ejecutar la imagen que contrasta mem.S con una referencia byte a byte."""
import re
import subprocess
import sys

# 218 tamaños x (16 memset + 256 memcpy + 16*23 memmove) + rellenos
CHECKS = 218 * (16 + 256 + 16 * 23) + 72 * 3 * 4


def validate(text):
    if "MEM ERROR" in text.split("MEM: alignment trap", 1)[0]:
        raise SystemExit(f"mem.S no coincide con la referencia:\n{text}")
    if f"MEM: checks={CHECKS}\nNANO_MEM_OK\n" not in text:
        raise SystemExit(f"prueba incompleta:\n{text}")
    # EC 0x25 (aborto de datos en EL1), DFSC 0x21 (alineación).
    match = re.search(r"alignment trap MEM ERROR: excepcion slot/esr/elr \d+ (\d+) \d+\n", text)
    if not match or int(match[1]) >> 26 != 0x25 or int(match[1]) & 0x3f != 0x21:
        raise SystemExit(f"QEMU no comprobó la alineación:\n{text}")


def main():
    process = subprocess.Popen(
        ["qemu-system-aarch64", "-machine", "virt-8.2,virtualization=off,secure=off,gic-version=2",
         "-cpu", "cortex-a53", "-smp", "1", "-m", "32M", "-nic", "none", "-display", "none",
         "-monitor", "none", "-serial", "stdio", "-no-reboot", "-kernel", sys.argv[1]],
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    import threading
    timer = threading.Timer(120, process.kill)
    timer.start()
    text = ""
    try:
        for line in process.stdout:
            text += line
            if "MEM ERROR" in line:
                break
    finally:
        timer.cancel()
        process.kill()
        process.wait()
    validate(text)
    print(f"mem.S y fill.S: {CHECKS} comparaciones con alineación estricta: OK")


if __name__ == "__main__":
    main()
