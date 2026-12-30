"""Una máquina virtual con dekeOS, manejada por QMP."""
import json
import os
from pathlib import Path
import select
import socket
import struct
import subprocess
import tempfile
import time
import zlib

ROOT = Path(__file__).resolve().parents[1]
ROM = Path(os.environ.get("DEKEOS_ROM", ROOT / "zig-out/bin/dekeos.rom"))
WIDTH, HEIGHT = 320, 240
DISK_BYTES = (8 + 8 * 2 * 8) * 512
KEYS = {" ": "spc", "\n": "ret", ".": "dot", ",": "comma", "-": "minus", "=": "equal", "/": "slash",
        ";": "semicolon", "'": "apostrophe", "[": "bracket_left", "]": "bracket_right"}
SHIFTED = {"+": "=", "*": "8", ":": ";", "?": "/", "!": "1", "#": "3", "(": "9", ")": "0", '"': "'", "_": "-"}


def command(rom=ROM, memory="24K", disk=None, qmp=None, display="none", pointer="tablet", extra=()):
    args = ["qemu-system-aarch64", "-machine", "virt-8.2,gic-version=2", "-cpu", "cortex-a53", "-m", memory,
            "-nic", "none", "-global", "virtio-mmio.force-legacy=false", "-bios", str(rom),
            "-device", "virtio-gpu-device", "-device", "virtio-keyboard-device",
            "-device", f"virtio-{pointer}-device", "-monitor", "none", "-serial", "stdio", "-display", display]
    if disk is not None:
        args += ["-drive", f"if=none,id=d,format=raw,file={disk}", "-device", "virtio-blk-device,drive=d"]
    if qmp is not None:
        args += ["-qmp", f"unix:{qmp},server=on,wait=off"]
    return args + list(extra)


class Machine:
    def __init__(self, disk=None, arguments=None, **options):
        """`arguments` arranca otro sistema con la misma instrumentación."""
        self.work = tempfile.TemporaryDirectory()
        path = self.work.name + "/qmp"
        self.process = subprocess.Popen(
            command(disk=disk, qmp=path, **options) if arguments is None else
            arguments + ["-qmp", f"unix:{path},server=on,wait=off"], stdin=subprocess.DEVNULL,
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.serial = b""
        self.own = arguments is None
        self.rings = None
        self.from_keyboard = None
        self.in_flight = 0
        self.socket = socket.socket(socket.AF_UNIX)
        for _ in range(500):
            try:
                self.socket.connect(path)
                break
            except OSError:
                if self.process.poll() is not None:
                    raise RuntimeError(self.process.stderr.read().decode())
                time.sleep(0.01)
        self.file = self.socket.makefile("rwb")
        self.file.readline()
        self.qmp("qmp_capabilities")

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.stop()

    def stop(self):
        """Corte de corriente: sin avisar al invitado."""
        self.process.kill()
        self.process.wait()
        self.process.stdout.close()
        self.process.stderr.close()
        self.file.close()
        self.socket.close()
        self.work.cleanup()

    def qmp(self, name, **arguments):
        self.file.write(json.dumps({"execute": name, "arguments": arguments}).encode() + b"\n")
        self.file.flush()
        while True:
            reply = json.loads(self.file.readline())
            if "error" in reply:
                raise RuntimeError(reply["error"])
            if "return" in reply:
                return reply["return"]

    def wait_serial(self, wanted, timeout=10):
        deadline = time.monotonic() + timeout
        while self.serial.count(wanted[:1]) < len(wanted):
            if not select.select([self.process.stdout], [], [], max(0, deadline - time.monotonic()))[0]:
                raise AssertionError(f"sin {wanted}: {self.serial}")
            self.serial += self.process.stdout.read1(64)

    def screen(self):
        path = self.work.name + "/s.ppm"
        self.qmp("screendump", filename=path)
        data = Path(path).read_bytes()
        header = b"P6\n%d %d\n255\n" % (WIDTH, HEIGHT)
        assert data.startswith(header), data[:20]
        return data[len(header):]

    def settled(self, quiet=0.06):
        """Pantalla cuando deja de cambiar."""
        if self.own:
            self.drain()
        last = self.screen()
        stable = time.monotonic()
        while time.monotonic() - stable < quiet:
            time.sleep(0.01)
            now = self.screen()
            if now != last:
                last, stable = now, time.monotonic()
        return last

    def half(self, address):
        reply = self.qmp("human-monitor-command", **{"command-line": f"xp /1hx {address}"})
        return int(reply.split(":")[1], 16)

    def symbol(self, name):
        """Dirección física de una variable del sistema, según la tabla del ELF."""
        data = ROM.with_suffix(".elf").read_bytes()
        at, = struct.unpack_from("<Q", data, 40)
        count, = struct.unpack_from("<H", data, 60)
        sections = [struct.unpack_from("<IIQQQQIIQQ", data, at + 64 * i) for i in range(count)]
        table = next(s for s in sections if s[1] == 2)
        names = sections[table[6]][4]
        for entry in range(table[4], table[4] + table[5], 24):
            text, _, _, _, value, _ = struct.unpack_from("<IBBHQQ", data, entry)
            if data[names + text:].split(b"\0", 1)[0] == name.encode():
                return value - 0xa00000 + 0x40000000
        raise KeyError(name)

    def words(self, address, count):
        reply = self.qmp("human-monitor-command", **{"command-line": f"xp /{count}wx {address}"})
        return [int(w, 16) for line in reply.splitlines() for w in line.split(":")[1].split()]

    def send(self, *events):
        """Envía sucesos sin pasar de los que caben en la cola: QEMU tira los que sobran.

        Teclado y ratón van por colas distintas, sin orden entre ellas: al cambiar de uno a
        otro se espera, o una tecla podría adelantar al clic que elige su ventana."""
        keyboard = events[0]["type"] == "key"
        if self.own and (self.in_flight + len(events) + 1 > 32 or keyboard != self.from_keyboard):
            self.drain()
        self.from_keyboard = keyboard
        self.in_flight += len(events) + 1  # QEMU añade el de fin de grupo
        self.qmp("input-send-event", events=list(events))

    def drain(self, timeout=10):
        """Espera a que el sistema haya recogido todo, mirando sus colas en la memoria."""
        if self.rings is None:
            self.rings = [self.qmp("x-query-virtio-queue-status", path=d["path"], queue=0)
                          for d in self.qmp("x-query-virtio") if d["name"] == "virtio-input"]
        deadline = time.monotonic() + timeout
        for r in self.rings:
            while (self.half(r["vring-avail"] + 2) - self.half(r["vring-used"] + 2)) & 0xFFFF != r["vring-num"]:
                if time.monotonic() > deadline:
                    raise AssertionError("el sistema no lee la entrada")
        self.in_flight = 0

    def handled(self):
        """Espera a que esté atendido, no solo leído, todo lo enviado: el sistema va en
        orden, así que empezar con una tecla más implica haber terminado con las anteriores."""
        self.drain()
        self.key("shift")
        self.drain()
        first, last = self.symbol("main.first"), self.symbol("main.last")
        deadline = time.monotonic() + 10
        while self.half(first) != self.half(last):
            if time.monotonic() > deadline:
                raise AssertionError("el sistema no atiende la entrada")

    def key(self, name, down=None):
        for state in ([True, False] if down is None else [down]):
            self.send({"type": "key", "data": {"down": state, "key": {"type": "qcode", "data": name}}})

    def together(self, *names):
        """Varias teclas en un solo grupo: el sistema las lee juntas y repinta una vez."""
        self.send(*({"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": n}}}
                    for n in names for down in (True, False)))

    def type(self, text):
        for c in text:
            upper = c in SHIFTED or c.isupper()
            base = SHIFTED.get(c, c).lower()
            if upper:
                self.key("shift", True)
            self.key(KEYS.get(base, base))
            if upper:
                self.key("shift", False)

    def move(self, x, y):
        scale = lambda v, size: -(-v * 32768 // size)
        self.send({"type": "abs", "data": {"axis": "x", "value": scale(x, WIDTH)}},
                  {"type": "abs", "data": {"axis": "y", "value": scale(y, HEIGHT)}})

    def button(self, down):
        self.send({"type": "btn", "data": {"button": "left", "down": down}})

    def click(self, x, y):
        self.move(x, y)
        self.button(True)
        self.button(False)


def blank_disk(path):
    Path(path).write_bytes(bytes(DISK_BYTES))
    return path


def png(pixels, scale=1):
    rows = []
    for y in range(HEIGHT):
        row = pixels[y * WIDTH * 3:(y + 1) * WIDTH * 3]
        wide = b"".join(row[i:i + 3] * scale for i in range(0, len(row), 3))
        rows += [b"\0" + wide] * scale
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", WIDTH * scale, HEIGHT * scale, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b""))
