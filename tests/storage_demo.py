"""Ejecutar únicamente con una imagen temporal recién creada."""
from pathlib import Path
import subprocess
import sys
import tempfile
from make_fat16 import make
from storage_smoke import command
with tempfile.TemporaryDirectory(prefix="nano-storage-demo-") as work:
    image=Path(work)/"demo.img"
    make(image)
    print("Imagen FAT16 desechable; Ctrl-C termina QEMU y elimina la imagen.",flush=True)
    subprocess.run(command(sys.argv[1],"32",image),check=True)
