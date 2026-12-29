"""dekeOS frente a NanoOS en el mismo QEMU: python3 tools/race.py ../nano-os [vueltas]

Tiempo: desde que la CPU virtual empieza a ejecutar hasta que la GPU recibe la orden de
enseñar el primer fotograma. No incluye lo que tarda QEMU en arrancar, igual para los dos.
Instrucciones: las que ejecuta el invitado; no dependen del anfitrión.
"""
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
NANO = Path(sys.argv[1]).resolve()
sys.path[:0] = [str(ROOT / "tests"), str(ROOT / "tools"), str(NANO / "tests")]
import disk
import machine
from make_fat16 import make
import persistent_smoke

FLUSH = "virtio_gpu_cmd_res_flush"


def system(name, image):
    if name == "dekeOS":
        image.write_bytes(disk.new(b"nota\n"))
        return machine.command(disk=image)
    image.unlink(missing_ok=True)
    make(image)
    # Kernel sin registro por consola: la variante más rápida de NanoOS.
    return persistent_smoke.command(str(NANO / "zig-out/bin/nano-persistent.elf"), 32, image, log=False)


def first_frame(name, work):
    log = work / "log"
    log.write_bytes(b"")
    m = machine.Machine(arguments=system(name, work / "d.img") + ["-S", "-trace", FLUSH, "-D", str(log)])
    try:
        time.sleep(0.05)
        start = time.perf_counter()
        m.qmp("cont")
        with log.open("rb") as f:
            while not f.read():
                if time.perf_counter() - start > 10:
                    raise RuntimeError(name + ": sin imagen")
        return (time.perf_counter() - start) * 1000
    finally:
        m.stop()


def instructions(name, work, keys):
    out = work / "out"
    os.environ["DEKE_COUNT_OUT"] = str(out)
    m = machine.Machine(arguments=system(name, work / "d.img") + ["-plugin", str(work / "count.so")])
    try:
        deadline = time.monotonic() + 10
        while True:  # mientras no haya modo de vídeo, el volcado tiene otro tamaño
            try:
                m.screen()
                break
            except AssertionError:
                if time.monotonic() > deadline:
                    raise
        m.settled(0.4)
        for _ in range(keys):
            m.type("a")
            m.settled(0.04)
        m.qmp("quit")
        m.process.wait()
    finally:
        m.stop()
    return sum(int(line.split()[1]) for line in out.read_text().splitlines())


def main():
    rounds = int(sys.argv[2]) if len(sys.argv) > 2 else 20
    names = ["dekeOS", "NanoOS"]
    with tempfile.TemporaryDirectory() as d:
        work = Path(d)
        subprocess.run(["cc", "-shared", "-fPIC", "-O2", "-Wl,--unresolved-symbols=ignore-all", "-o",
                        str(work / "count.so"), str(ROOT / "tools/count.c")], check=True)
        times = {n: [] for n in names}
        for i in range(rounds):  # intercalados y alternando quién va primero
            for n in names if i % 2 else names[::-1]:
                times[n].append(first_frame(n, work))
        for n in names:
            boot, typed = instructions(n, work, 0), instructions(n, work, 10)
            t = sorted(times[n])
            print(f"{n}: primer fotograma {statistics.median(t):.2f} ms (de {t[0]:.2f} a {t[-1]:.2f}, {rounds} arranques); "
                  f"{boot} instrucciones hasta el escritorio; {(typed - boot) / 10:.0f} por letra escrita")


if __name__ == "__main__":
    main()
