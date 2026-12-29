"""Ejecutar el escritorio persistente con una imagen temporal propia."""
from pathlib import Path
import subprocess
import sys
import tempfile
from make_fat16 import make
from persistent_smoke import command

with tempfile.TemporaryDirectory(prefix="nano-persistent-demo-") as directory:
    image=Path(directory)/"fat.img"
    make(image)
    print("Imagen desechable. F2 guarda la nota de 16 bytes; Ctrl-C cierra QEMU.",flush=True)
    subprocess.run(command(sys.argv[1],sys.argv[2] if len(sys.argv)>2 else 32,image,display=None,log=False),check=True)
