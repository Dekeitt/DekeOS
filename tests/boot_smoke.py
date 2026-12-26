"""Arranca el ELF en una VM aislada; exige marcadores reales y una salida sin errores."""
import subprocess
import sys

ELF = sys.argv[1]
COMMAND = [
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
    "-kernel", ELF,
]
try:
    result = subprocess.run(COMMAND, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=5, check=False)
except subprocess.TimeoutExpired as stopped:
    output = stopped.stdout or b""
else:
    # El kernel está diseñado para permanecer en espera, no salir.
    print(result.stdout.decode("utf-8", errors="replace"))
    raise SystemExit(f"QEMU salió antes de tiempo (código {result.returncode})")

print(output.decode("utf-8", errors="replace"))
expected = (b"NanoOS 0.1 | AArch64 / Zig", b"CPU: EL1; BSS: OK", b"NANO_BOOT_OK")
if b"BOOT ERROR" in output or not all(marker in output for marker in expected):
    raise SystemExit("Fallo de arranque: faltan marcadores o se produjo un error")
print("SMOKE OK: kernel AArch64 alcanzó la espera en EL1.")
