"""Prueba del kernel invitado: arranque, BRK recuperable y varias IRQ reales."""
import re
import subprocess
import sys


def validate(output: bytes) -> int:
    if b"BOOT ERROR" in output or b"FATAL EXCEPTION" in output or b"IRQ inesperada" in output:
        raise ValueError("el kernel notificó un error")

    markers = (
        b"NanoOS 0.1 | AArch64 / Zig",
        b"CPU: EL1; BSS: OK",
        b"NANO_BOOT_OK",
        b"VECTORS: VBAR=",
        b"EXC: BRK ",
        b"NANO_EXCEPTION_OK",
        b"GICv2: timer INTID=30",
        b"TIMER: frequency=",
        b"TIMER: IRQ count=",
        b"NANO_TIMER_OK",
    )
    position = 0
    for marker in markers:
        position = output.find(marker, position)
        if position < 0:
            raise ValueError(f"falta marcador o está fuera de orden: {marker!r}")
        position += len(marker)

    vector = re.search(rb"VECTORS: VBAR=(0x[0-9a-f]{16})\r?\n", output)
    if not vector:
        raise ValueError("no hay una VBAR de 64 bits")
    vbar = int(vector[1], 16)
    if not 0x40080000 <= vbar < 0x42000000 or vbar % 2048:
        raise ValueError("VBAR fuera del kernel o mal alineada")

    brk = re.search(
        rb"EXC: BRK slot=4 ESR=(0x[0-9a-f]{16}) ELR=(0x[0-9a-f]{16}) "
        rb"FAR=0x[0-9a-f]{16} SPSR=(0x[0-9a-f]{16})\r?\n", output
    )
    if not brk:
        raise ValueError("faltan registros del BRK desde EL1h")
    esr, elr, spsr = (int(value, 16) for value in brk.groups())
    if ((esr >> 26) & 0x3f) != 0x3c or (esr & 0xffff) != 0x4e41:
        raise ValueError("síndrome de BRK inesperado")
    if not 0x40080000 <= elr < 0x42000000 or elr % 4:
        raise ValueError("ELR fuera del kernel o mal alineado")
    if spsr & 0xf != 5:  # M[3:0] = 0101, AArch64 EL1h.
        raise ValueError("el BRK no procede de EL1h")

    clock = re.search(rb"TIMER: frequency=([1-9][0-9]*) Hz, rate=10 Hz\r?\n", output)
    if not clock:
        raise ValueError("frecuencia o tasa de temporizador inválida")
    count = re.search(rb"TIMER: IRQ count=([0-9]+)\r?\n", output)
    if not count or int(count[1]) < 3:
        raise ValueError("menos de tres IRQ contabilizadas")
    return int(count[1])


def main() -> None:
    command = [
        "qemu-system-aarch64",
        "-machine", "virt-8.2,virtualization=off,secure=off,gic-version=2",
        "-cpu", "cortex-a53",
        "-smp", "1",
        "-m", "32M",
        "-nic", "none",
        "-display", "none",
        "-monitor", "none",
        "-serial", "stdio",
        "-no-reboot",
        "-kernel", sys.argv[1],
    ]
    try:
        result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                timeout=5, check=False)
    except subprocess.TimeoutExpired as stopped:
        output = stopped.stdout or b""
    else:
        print(result.stdout.decode("utf-8", errors="replace"))
        raise SystemExit(f"QEMU salió antes de tiempo (código {result.returncode})")

    print(output.decode("utf-8", errors="replace"))
    try:
        ticks = validate(output)
    except ValueError as error:
        raise SystemExit(f"Fallo de prueba: {error}") from error
    print(f"SMOKE OK: EL1, BRK/ERET, contexto e IRQ de temporizador ({ticks} ticks).")


if __name__ == "__main__":
    main()
