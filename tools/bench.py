"""dekeOS frente a NanoOS, acción por acción, en el mismo QEMU.

    python3 tools/bench.py ../nano-os [rondas]

NanoOS debe estar compilado: `zig build persistent-image persistent-low-image`.

- Tiempo: desde que QEMU recibe la tecla (o suelta la CPU, en el arranque) hasta que su GPU
  atiende la última orden de enseñar, según las marcas de hora del propio QEMU. Es emulación:
  solo vale para comparar los dos sistemas. Máquinas de una en una, alternando el orden.
- Instrucciones: las del invitado, por diferencia con una máquina de control que hace lo
  mismo menos la acción. No dependen del anfitrión.
- Órdenes de GPU y operaciones de disco (lecturas + escrituras + FLUSH): contadas por QEMU.
- Cola: P95 y máximo de las mismas muestras. A/A compara la mediana de las rondas pares con
  la de las impares del mismo sistema: lo que se aparta de 1 es ruido.
"""
import collections
import concurrent.futures
import os
from pathlib import Path
import statistics
import struct
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tests"), str(ROOT / "tools")]
import disk
import machine

NAMES = ["dekeOS", "NanoOS"]
HELLO = ["h", "o", "l", "a", "spc", "m", "u", "n", "d", "o"]
SHORT = b"Lista de la compra\nPan, leche y huevos\nPilas\n"
LONG = b"".join(b"linea %03d del texto\n" % i for i in range(180))  # 3.780 bytes
DENSE = b"".join(b"%06d " % i for i in range(540))  # 3.780 bytes sin saltos: filas completas
QUIET = 0.02  # sin órdenes durante este tiempo, la acción ha terminado
REPEATS = 10
TRACES = ["vm_state_notify", "input_event_key_qcode", "virtio_gpu_cmd_*", "virtio_gpu_update_cursor", "virtio_blk_handle_read", "virtio_blk_handle_write", "virtio_blk_req_complete"]


def at_end(image, text):
    """Cursor al final, como abre NanoOS."""
    serial, copy, s = disk.sessions(image)[-1]
    s = s[:216] + struct.pack("<H", len(text)) + s[218:]
    image[copy * 512:copy * 512 + 512] = disk.seal(bytes(s), serial)
    return image


def arguments(name, image, note, memory=None):
    if name == "dekeOS":
        image.write_bytes(at_end(disk.new(note), note))
        return machine.command(disk=image, pointer="mouse")
    import make_fat16
    import persistent_smoke
    image.unlink(missing_ok=True)
    make_fat16.make(image)
    image.write_bytes(make_fat16.saved_note(image.read_bytes(), note))
    kernel = "nano-persistent-low.elf" if memory else "nano-persistent.elf"
    return persistent_smoke.command(str(NANO / "zig-out/bin" / kernel), memory or 32, image, log=False)


class Run:
    def __init__(self, name, work, note, plugin=None, memory=None):
        self.out = work / "out"
        log = work / "log"
        log.write_bytes(b"")
        extra = ["-S", "-msg", "timestamp=on", "-D", str(log)]
        for t in TRACES:
            extra += ["-trace", t]
        if plugin:
            os.environ["DEKE_COUNT_OUT"] = str(self.out)
            extra += ["-plugin", str(plugin)]
        self.m = machine.Machine(arguments=arguments(name, work / "d.img", note, memory) + extra)
        self.log = log.open()
        self.rest = ""

    def lines(self):
        """[(segundos, suceso)] según el reloj de QEMU."""
        self.rest += self.log.read()
        *whole, self.rest = self.rest.split("\n")
        return [(float(t), e.split()[0]) for t, e in (w.split("@", 1)[1].split(":", 1) for w in whole)]

    def until_shown(self, first, quiet=QUIET, timeout=5):
        """(ms desde el suceso `first` hasta la última orden de enseñar, sucesos)."""
        seen, last, begin = [], time.perf_counter(), time.perf_counter()
        while True:
            new, now = self.lines(), time.perf_counter()
            if new:
                seen += new
                last = now
            shown = [t for t, e in seen if e == "virtio_gpu_cmd_res_flush"]
            if shown and now - last > quiet:
                start = next(t for t, e in seen if e == first)
                return (shown[-1] - start) * 1000, collections.Counter(e for _, e in seen)
            if now - begin > timeout:
                raise RuntimeError(f"sin respuesta: {seen}")
            time.sleep(0.001)

    def boot(self):
        self.m.qmp("cont")
        return self.until_shown("vm_state_notify", quiet=0.1)

    def press(self, key):
        self.m.key(key)
        return self.until_shown("input_event_key_qcode")

    def finish(self):
        try:
            if self.m.process.poll() is None and self.out.exists() is False:
                self.m.qmp("quit")
                self.m.process.wait()
        finally:
            self.log.close()
            self.m.stop()
        if self.out.exists():
            return sum(int(l.split()[1]) for l in self.out.read_text().splitlines())


# nombre: (nota, preparación única, antes de cada repetición, acciones)
SCENES = {
    "Escribir una letra": (SHORT, {}, [], HELLO),
    "Escribir en mitad de una nota de 3,7 KB": (LONG, {"dekeOS": ["up"] * 12, "NanoOS": ["up"] * 12}, [], HELLO),
    "Borrar una letra": (SHORT + b"abcdefghijkl", {}, [], ["backspace"]),
    "Nueva línea": (SHORT, {}, [], ["ret"]),
    "Mover el cursor": (SHORT + b"abcdefghijkl", {}, [], ["left"]),
    "Desplazar el texto, líneas completas": (DENSE, {"dekeOS": ["up"] * 21, "NanoOS": ["up"] * 14}, [], ["up"]),
    "Desplazar el texto una línea": (LONG, {"dekeOS": ["up"] * 21, "NanoOS": ["up"] * 14}, [], ["up"]),
    "Desplazar a pantalla completa (NanoOS, en su ventana)": (LONG, {"dekeOS": ["f11"] + ["up"] * 24, "NanoOS": ["up"] * 14}, [], ["up"]),
    "Cambiar de ventana": (SHORT, {}, [], ["tab"]),
    "Tecla en la calculadora": (SHORT, {"dekeOS": ["tab", "tab"], "NanoOS": ["tab"]}, [], list("7c")),
    "Guardar una nota corta": (SHORT, {}, ["a"], ["f2"]),
    "Guardar una nota de 3,7 KB": (LONG, {}, ["a"], ["f2"]),
}


def scene(name, title, work, plugin=None, acting=True):
    note, setup, before, actions = SCENES[title]
    r = Run(name, work, note, plugin)
    times, events = [], collections.Counter()
    try:
        r.boot()
        for k in setup.get(name, []):
            r.press(k)
        for i in range(REPEATS):
            for k in before:
                r.press(k)
            if acting:
                t, seen = r.press(actions[i % len(actions)])
                times.append(t)
                events += seen
            else:
                time.sleep(QUIET)
        if plugin is None:
            r.out = work / "none"
    finally:
        count = r.finish()
    return times, events, count


def instructions(name, title, base, plugin):
    totals = []
    for acting in (True, False):
        with tempfile.TemporaryDirectory(dir=base) as d:
            totals.append(scene(name, title, Path(d), plugin, acting)[2])
    return (totals[0] - totals[1]) / REPEATS


def boot(name, base, plugin=None, memory=None, rest=0):
    with tempfile.TemporaryDirectory(dir=base) as d:
        r = Run(name, Path(d), SHORT, plugin, memory)
        try:
            t, seen = r.boot()
            time.sleep(rest)
        finally:
            count = r.finish()
        return t, seen, count


def summary(events, n=1):
    gpu = sum(v for k, v in events.items() if k.startswith("virtio_gpu_cmd")) / n
    read, write, every = (events["virtio_blk_" + e] / n for e in ("handle_read", "handle_write", "req_complete"))
    return gpu, read, write, every - read - write


def number(x):
    return f"{x:.0f}" if x >= 10 or x == int(x) else f"{x:.1f}"


def tail(title, times, rounds):
    """Una fila de la segunda tabla."""
    cells = []
    for s in NAMES:
        v = sorted(times[s])
        size = len(v) // rounds
        halves = [statistics.median([t for i, t in enumerate(times[s]) if i // size % 2 == h]) for h in (0, 1)]
        cells += [f"{v[-(-len(v) * 95 // 100) - 1]:.2f}", f"{v[-1]:.2f}", f"{halves[1] / halves[0]:.2f}"]
    return f"| {title} | " + " | ".join(cells) + " |"


def row(title, times, counts, events, n):
    ms = [statistics.median(times[s]) for s in NAMES]
    ops = [summary(events[s], n[s]) for s in NAMES]
    print(f"| {title} | {ms[0]:.2f} | {ms[1]:.2f} | {ms[1] / ms[0]:.1f}× | {counts[0]:.0f} | {counts[1]:.0f} | {counts[1] / counts[0]:.1f}× | "
          + " / ".join(number(o[0]) for o in ops) + " | " + " / ".join("+".join(number(x) for x in o[1:]) for o in ops) + " |", flush=True)


def main():
    global NANO
    NANO = Path(sys.argv[1]).resolve()
    sys.path.append(str(NANO / "tests"))
    rounds = int(sys.argv[2]) if len(sys.argv) > 2 else 4
    with tempfile.TemporaryDirectory() as d:
        base = Path(d)
        plugin = base / "count.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-O2", "-Wl,--unresolved-symbols=ignore-all", "-o",
                        str(plugin), str(ROOT / "tools/count.c")], check=True)
        # Cada máquina deja su recuento en su carpeta: por eso, un proceso por escena.
        with concurrent.futures.ProcessPoolExecutor(3) as pool:
            jobs = {(t, s): pool.submit(instructions, s, t, base, plugin) for t in SCENES for s in NAMES}
            idle = {s: [pool.submit(boot, s, base, plugin, None, rest) for rest in (0, 5)] for s in NAMES}
            low = pool.submit(boot, "NanoOS", base, plugin, "216K")
            counted = {k: j.result() for k, j in jobs.items()}
            idle = {s: [j.result()[2] for j in v] for s, v in idle.items()}
            low = low.result()[2]
        print("| | ms dekeOS | ms NanoOS | | instr. dekeOS | instr. NanoOS | | órdenes GPU | disco |")
        print("|---|---:|---:|---:|---:|---:|---:|---:|---:|")
        times = {s: [] for s in NAMES}
        events = {s: collections.Counter() for s in NAMES}
        small = []
        for i in range(rounds * 5):
            for s in NAMES if i % 2 else NAMES[::-1]:
                t, seen, _ = boot(s, base)
                times[s].append(t)
                events[s] += seen
            small.append(boot("NanoOS", base, None, "216K")[0])
        tails = [tail("Arrancar", times, rounds * 5)]
        row("Arrancar", times, [idle[s][0] for s in NAMES], events, {s: rounds * 5 for s in NAMES})
        for title in SCENES:
            times = {s: [] for s in NAMES}
            events = {s: collections.Counter() for s in NAMES}
            for i in range(rounds):
                for s in NAMES if i % 2 else NAMES[::-1]:
                    with tempfile.TemporaryDirectory(dir=base) as w:
                        t, seen, _ = scene(s, title, Path(w))
                    times[s] += t
                    events[s] += seen
            row(title, times, [counted[title, s] for s in NAMES], events, {s: rounds * REPEATS for s in NAMES})
            tails.append(tail(title, times, rounds))
        print("\n| ms | P95 dekeOS | máx. dekeOS | A/A dekeOS | P95 NanoOS | máx. NanoOS | A/A NanoOS |")
        print("|---|---:|---:|---:|---:|---:|---:|")
        print("\n".join(tails))
        print(f"\nNanoOS con 216 KiB: arranque {statistics.median(small):.2f} ms, {low} instrucciones")
        for s in NAMES:
            print(f"{s} en reposo: {(idle[s][1] - idle[s][0]) / 5:.0f} instrucciones por segundo")


if __name__ == "__main__":
    main()
