"""Cuenta las instrucciones que ejecuta dekeOS, por función, con un complemento de QEMU.

Contar no depende de la velocidad ni de la carga del ordenador anfitrión.
"""
import bisect
import collections
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tests"), str(ROOT / "tools")]
import disk
from machine import Machine, ROM

ELF = ROOT / "zig-out/bin/dekeos.elf"


def symbols():
    table = subprocess.run([os.environ.get("NM", "aarch64-linux-gnu-nm"), "-n", str(ELF)],
                           check=True, capture_output=True, text=True).stdout
    return [(int(a, 16), name) for a, kind, name in (l.split(maxsplit=2) for l in table.splitlines()) if kind in "tT"]


def run(actions, note=disk.WELCOME, rom=ROM, **options):
    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        subprocess.run(["cc", "-shared", "-fPIC", "-O2", "-Wl,--unresolved-symbols=ignore-all", "-o",
                        str(work / "count.so"), str(ROOT / "tools/count.c")], check=True)
        image = work / "d.img"
        image.write_bytes(disk.new(note))
        os.environ["DEKE_COUNT_OUT"] = str(work / "out")
        m = Machine(image, rom=rom, extra=["-plugin", str(work / "count.so")], **options)
        m.wait_serial(b"D")
        m.settled()
        actions(m)
        m.settled()
        m.qmp("quit")
        m.process.wait()
        m.stop()
        table = symbols()
        starts = [a for a, _ in table]
        counts = collections.Counter()
        for line in (work / "out").read_text().splitlines():
            pc, n = line.split()
            counts[table[bisect.bisect_right(starts, int(pc, 16)) - 1][1]] += int(n)
        return counts


def main():
    nothing = lambda m: None
    boot = run(nothing)
    print("arranque hasta el escritorio:", sum(boot.values()))
    for name, n in boot.most_common(14):
        print(f"  {n:7} {name}")
    scenes = {
        "20 teclas en la nota": (20, lambda m: [(m.type(c), m.settled(0.02)) for c in "abcdefghij klmnop qr"]),
        "10 movimientos del ratón": (10, lambda m: [(m.move(20 + i * 9, 30 + i * 5), m.settled(0.02)) for i in range(10)]),
        "guardar (F2)": (1, lambda m: (m.type("a"), m.settled(0.02), m.key("f2"), m.settled())),
    }
    for name, (times, action) in scenes.items():
        c = run(action)
        c.subtract(boot)
        print(f"{name}: {sum(c.values()) / times:.0f} por acción")
        for f, n in c.most_common(8):
            print(f"  {n / times:7.0f} {f}")


if __name__ == "__main__":
    main()
