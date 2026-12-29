"""Abre dekeOS en una ventana de QEMU: python3 tools/run.py [disco.img]"""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tests"), str(ROOT / "tools")]
import disk
import machine

image = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "dekeos.img"
if not image.exists():
    with image.open("xb") as f:
        f.write(disk.new())
    print("Disco nuevo:", image)
args = machine.command(disk=image)
i = args.index("-display")
del args[i:i + 2]
sys.exit(subprocess.call(args))
