"""Descripción de hardware de QEMU sin su relleno: 7,5 KB en vez de 1 MiB.

QEMU reserva 1 MiB para el DTB que genera. Un kernel cargado por debajo del primer
MiB necesita que se le pase ya recortado; QEMU completa la RAM y los argumentos."""
from pathlib import Path
import struct
import subprocess


def compact(data):
    """Quitar lo que sigue al último bloque. No cambia ningún otro byte."""
    header = list(struct.unpack_from(">10I", data))
    if header[0] != 0xd00dfeed or header[1] > len(data) or header[5] != 17:
        raise ValueError("DTB inválido")
    end = max(header[2] + header[9], header[3] + header[8])
    if not 40 <= header[4] < end <= header[1]:
        raise ValueError("bloques del DTB fuera de sitio")
    header[1] = end
    return struct.pack(">10I", *header) + data[40:end]


def generate(output):
    output = Path(output)
    subprocess.run(["qemu-system-aarch64", "-machine",
                    f"virt-8.2,virtualization=off,secure=off,gic-version=2,dumpdtb={output}",
                    "-cpu", "cortex-a53", "-smp", "1", "-m", "32M", "-nic", "none", "-display", "none",
                    "-global", "virtio-mmio.force-legacy=false"],
                   check=True, capture_output=True, timeout=20)
    output.write_bytes(compact(output.read_bytes()))
    return output
