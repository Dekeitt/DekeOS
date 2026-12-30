"""Pruebas de dekeOS en QEMU. El disco, leído desde fuera, es el árbitro del contenido;
la pantalla tras un arranque limpio, el árbitro de cada repintado parcial."""
from pathlib import Path
import random
import struct
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tests"), str(ROOT / "tools")]
import disk
import devices
from chip8 import Chip8, random_program
from gdb import Gdb
from machine import Machine, ROM, WIDTH, HEIGHT, command

DESK, PANEL, ACCENT = b"\x10\x16\x1f", b"\x1d\x27\x35", b"\x2f\xb3\x9a"
DIM = b"\x34\x43\x5a"
INK = b"\x9f\xb0\xc6"
LABEL = (242, 0, WIDTH, 14)
KEYS = {"left": "left", "right": "right", "up": "up", "down": "down", "home": "home", "end": "end",
        "back": "backspace", "del": "delete"}
SCREENS = ROOT / "zig-out/screens"


def pixel(screen, x, y):
    return screen[(y * WIDTH + x) * 3:][:3]


def area(screen, x0, y0, x1, y1):
    return b"".join(screen[(y * WIDTH + x0) * 3:(y * WIDTH + x1) * 3] for y in range(y0, y1))


def fields(image):
    """La sesión vigente, campo a campo."""
    s = disk.sessions(image)[-1][2]
    windows = struct.unpack_from("<6h", s, 200)
    note, cursor, top, total, entry, operator, fresh, failed, full = struct.unpack_from("<BHHqqBBBB", s, 215)
    return {"serial": struct.unpack_from("<I", s, 4)[0], "windows": [windows[i:i + 2] for i in (0, 2, 4)],
            "order": tuple(s[212:215]), "note": note, "cursor": cursor, "top": top, "total": total,
            "entry": entry, "failed": failed, "full": full}


class Case(unittest.TestCase):
    label = None

    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.work = Path(work.name)
        self.image = self.work / "d.img"
        self.image.write_bytes(disk.new())

    def boot(self, image=True, wait=True, **options):
        m = Machine(self.image if image is True else image, **options)
        self.addCleanup(lambda: m.process.poll() is None and m.stop())
        if wait:
            m.wait_serial(b"D")
            m.settled()
        return m

    def disk(self):
        return bytearray(self.image.read_bytes())

    def reference_label(self):
        """El letrero «guardado», tal como sale al arrancar con un disco nuevo."""
        if Case.label is None:
            with tempfile.TemporaryDirectory() as work:
                image = Path(work) / "d.img"
                image.write_bytes(disk.new())
                with Machine(image) as m:
                    m.wait_serial(b"D")
                    deadline = time.monotonic() + 5
                    while INK not in (seen := area(m.screen(), *LABEL)):
                        self.assertLess(time.monotonic(), deadline, "sin letrero")
                    Case.label = seen
        return Case.label

    def wait_label(self, m, wanted, timeout=5):
        deadline = time.monotonic() + timeout
        while area(m.screen(), *LABEL) != wanted:
            self.assertLess(time.monotonic(), deadline, "el letrero no dice «guardado»")
            time.sleep(0.005)

    def saved(self, m):
        """Pide guardar y devuelve el disco cuando ha terminado."""
        m.key("f2")
        m.handled()
        return self.disk()

    def same_after_reset(self, m):
        """Lo que hay en pantalla es lo que pinta un arranque desde cero.

        El letrero va en el último repintado de un guardado: cuando dice «guardado», lo
        demás ya está pintado. Si no llega a decirlo, es un fallo del sistema."""
        self.wait_label(m, self.reference_label())
        now = m.settled()
        m.qmp("system_reset")
        m.wait_serial(b"D" * (m.serial.count(b"D") + 1))
        self.wait_label(m, self.reference_label())
        again = m.settled()
        if now != again:
            rows = [y for y in range(HEIGHT) if now[y * WIDTH * 3:(y + 1) * WIDTH * 3] != again[y * WIDTH * 3:(y + 1) * WIDTH * 3]]
            self.fail(f"repintado incompleto en las filas {rows}")


    def same_after_reset_full(self, m):
        """Lo mismo a pantalla completa, donde no hay letrero: cuenta la pantalla final."""
        self.assertEqual(fields(self.saved(m))["full"], 1)
        now = m.settled()
        m.qmp("system_reset")
        m.wait_serial(b"D" * (m.serial.count(b"D") + 1))
        deadline = time.monotonic() + 5
        while (again := m.settled()) != now and time.monotonic() < deadline:
            pass
        rows = [y for y in range(HEIGHT) if now[y * WIDTH * 3:(y + 1) * WIDTH * 3] != again[y * WIDTH * 3:(y + 1) * WIDTH * 3]]
        self.assertEqual(rows, [], "repintado incompleto en estas filas")
        return now


class Boot(Case):
    def test_desktop(self):
        m = self.boot()
        s = m.settled()
        self.assertEqual(pixel(s, 2, 100), DESK)
        self.assertEqual(pixel(s, 2, 2), PANEL)
        self.assertEqual(pixel(s, 170, 25), ACCENT)
        self.assertEqual(m.serial, b"D")
        SCREENS.mkdir(parents=True, exist_ok=True)
        from machine import png
        (SCREENS / "escritorio.png").write_bytes(png(s, 2))

    def test_memory(self):
        """24 KiB bastan y 16 no (QEMU redondea a múltiplos de 8)."""
        self.assertLessEqual(ROM.stat().st_size, 16 * 1024)
        small = self.boot(memory="16K", wait=False)
        with self.assertRaises(AssertionError):
            small.wait_serial(b"D", 1)
        large = self.boot(memory="1G", image=None)
        self.assertEqual(large.serial, b"D")

    def test_no_disk(self):
        m = self.boot(image=None)
        blank = m.settled()
        m.type("hola")
        typed = m.settled()
        self.assertNotEqual(area(blank, 10, 36, 174, 60), area(typed, 10, 36, 174, 60))
        m.key("f2")
        # Sin dónde guardar, cambiar de nota perdería el texto: no se cambia.
        m.click(200, 180)
        s = m.settled()
        self.assertEqual(area(typed, 12, 40, 172, 60), area(s, 12, 40, 172, 60))
        self.assertEqual(m.serial, b"D")

    def test_foreign_disk_untouched(self):
        noise = random.Random(1).randbytes(disk.BYTES)
        for content in (bytes(disk.BYTES), noise):
            self.image.write_bytes(content)
            m = self.boot()
            m.type("hola")
            m.key("f2")
            m.handled()
            m.settled(0.8)
            m.stop()
            self.assertEqual(self.image.read_bytes(), content)

    def test_mouse_or_keyboard_only(self):
        """Una sola entrada no es motivo para no arrancar."""
        from machine import command
        args = command()
        i = args.index("virtio-tablet-device")
        p = subprocess.Popen(args[:i - 1] + args[i + 1:], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
        try:
            self.assertEqual(p.stdout.read(1), b"D")
        finally:
            p.kill()
            p.wait()
            p.stdout.close()


class Editor(Case):
    COLUMNS = 26

    def start(self, t, at):
        i = t.rfind("\n", 0, at) + 1
        return at - (at - i) % self.COLUMNS

    def last(self, t, start):
        end = t.find("\n", start)
        end = min(len(t) if end < 0 else end, start + self.COLUMNS)
        return end - 1 if end == start + self.COLUMNS else end

    def following(self, t, start):
        end = t.find("\n", start)
        end = min(len(t) if end < 0 else end, start + self.COLUMNS)
        if end == start + self.COLUMNS:
            return end
        return end + 1 if end < len(t) else None

    def apply(self, t, at, action):
        s = self.start(t, at)
        if len(action) == 1:
            return (t, at) if len(t) == disk.CAPACITY else (t[:at] + action + t[at:], at + 1)
        if action == "back":
            return (t[:at - 1] + t[at:], at - 1) if at else (t, at)
        if action == "del":
            return t[:at] + t[at + 1:], at
        if action == "up":
            if s:
                p = self.start(t, s - 1)
                return t, min(p + at - s, self.last(t, p))
            return t, 0
        if action == "down":
            n = self.following(t, s)
            return t, len(t) if n is None else min(n + at - s, self.last(t, n))
        return t, {"left": max(at - 1, 0), "right": min(at + 1, len(t)), "home": s, "end": self.last(t, s)}[action]

    def fuzz(self, seed, text, full=False):
        r = random.Random(seed)
        self.image.write_bytes(disk.new(text.encode()))
        m = self.boot()
        if full:
            self.COLUMNS = 52
            m.key("f11")
        at, way = 0, True
        for _ in range(6):
            for _ in range(50):
                action = r.choice(["back", "del", "up", "down", "left", "right", "home", "end", "\n"]) if r.random() < 0.45 \
                    else r.choice("abc XYZ.,;+*?1290-=/")
                text, at = self.apply(text, at, action)
                m.type(action) if len(action) == 1 else m.key(KEYS[action])
                if r.random() < 0.3:
                    m.settled(0)  # deja que pinte a mitad: así hay muchos repintados distintos
            m.type("x")
            text, at = self.apply(text, at, "x")
            m.settled()
            image = self.saved(m)
            self.assertEqual(disk.read(image, 0).decode(), text)
            self.assertEqual(fields(image)["cursor"], at)
            if full:
                # Recorre la nota dando vueltas al anillo, con ediciones entre medias y sin
                # esperar: así quedan repintados pendientes cuando la vista se mueve.
                for _ in range(8):
                    for _ in range(r.choice([1, 2, 5, 30, 50])):
                        key = "down" if r.random() < (0.9 if way else 0.1) else "up"
                        text, at = self.apply(text, at, key)
                        m.key(key)
                    for action in r.choice([[], ["\n"], ["back"], ["a", "\n"], ["del", "b"]]):
                        text, at = self.apply(text, at, action)
                        m.type(action) if len(action) == 1 else m.key(KEYS[action])
                    group = [r.choice(["a", "b", "back", "del"]), "down" if way else "up", "down" if way else "up"]
                    for action in group:
                        text, at = self.apply(text, at, action)
                    m.together(*(KEYS.get(a, a) for a in group))
                    if r.random() < 0.4:
                        way = not way
                m.type("x")  # mover el cursor sin escribir no se guarda
                text, at = self.apply(text, at, "x")
                self.same_after_reset_full(m)
            else:
                self.same_after_reset(m)

    def test_fuzz_short(self):
        self.fuzz(1, "")

    def test_fuzz_wrapped(self):
        self.fuzz(2, "palabra " * 90)

    def test_fuzz_lines(self):
        self.fuzz(3, "".join("n" * (i % 53) + "\n" for i in range(60)))

    def test_fuzz_screen_wrapped(self):
        self.fuzz(12, "palabra " * 300, full=True)

    def test_fuzz_screen_lines(self):
        self.fuzz(13, "".join("n" * (i * 7 % 105) + "\n" for i in range(60)), full=True)

    def test_scroll_draws_one_row(self):
        """A pantalla completa, desplazar mueve la vista: no repinta las demás filas."""
        self.image.write_bytes(disk.new(b"".join(b"linea %d\n" % i for i in range(100))))
        log = self.work / "log"
        m = self.boot(extra=["-D", str(log), "-trace", "virtio_gpu_cmd_*"])
        m.key("f11")
        for _ in range(30):
            m.key("down")
            m.handled()
        m.settled()
        before = log.read_text().count("\n")
        for _ in range(20):
            m.key("down")
            m.handled()
        m.settled()
        new = log.read_text().split("\n")[before:]
        self.assertEqual(sum("set_scanout" in l for l in new), 20)
        self.assertLessEqual(len(new), 20 * 12)
        m.type("x")
        self.same_after_reset_full(m)

    def test_screen_mode(self):
        """F11 y Tab vuelven a las mismas ventanas, y el ratón sigue situando el cursor."""
        m = self.boot()
        windows = m.settled()
        m.key("f11")
        m.click(4 + 6 * 3, 1 + 10 * 2 + 3)
        m.type("*")
        self.assertEqual(disk.read(self.saved(m), 0), disk.WELCOME.replace(b"Escribe", b"Esc*ribe"))
        SCREENS.mkdir(parents=True, exist_ok=True)
        from machine import png
        (SCREENS / "pantalla.png").write_bytes(png(self.same_after_reset_full(m), 2))
        m.key("backspace")
        m.key("tab")
        self.assertEqual(fields(self.saved(m))["full"], 0)
        self.assertEqual(area(m.settled(), 180, 14, WIDTH, HEIGHT), area(windows, 180, 14, WIDTH, HEIGHT))
        self.same_after_reset(m)

    def test_screen_while_dragging(self):
        """Una ventana cogida se suelta al pasar a pantalla completa."""
        m = self.boot()
        m.type("a")
        before = fields(self.saved(m))["windows"]
        m.move(200, 27)
        m.button(True)
        m.key("f11")
        m.move(100, 100)
        m.button(False)
        self.same_after_reset_full(m)
        m.key("f11")
        self.assertEqual(fields(self.saved(m))["windows"], before)
        self.same_after_reset(m)

    def test_full(self):
        """Una nota llena no admite más ni pisa lo que hay detrás."""
        text = ("0123456789abcdef" * 256)[:disk.CAPACITY - 2]
        self.image.write_bytes(disk.new(text.encode()))
        m = self.boot()
        m.type("xyzw")
        self.assertEqual(disk.read(self.saved(m), 0).decode(), "xy" + text)
        self.same_after_reset(m)

    def test_burst(self):
        """400 teclas con la cola siempre tan llena como admite: 32 sucesos, unas 8 teclas."""
        self.image.write_bytes(disk.new(b""))
        m = self.boot()
        r = random.Random(4)
        text = "".join(r.choice("abcdefghij klmno\n") for _ in range(400))
        m.type(text)
        m.type("z")
        self.assertEqual(disk.read(self.saved(m), 0).decode(), text + "z")

    def test_click(self):
        m = self.boot()
        m.click(10 + 4 + 6 * 3, 23 + 17 + 9 * 2 + 3)  # tercera fila, cuarta columna
        m.type("*")
        self.assertEqual(disk.read(self.saved(m), 0), disk.WELCOME.replace(b"Escribe", b"Esc*ribe"))


class Desktop(Case):
    def test_calculator(self):
        m = self.boot()
        m.click(200, 28)
        r = random.Random(5)
        limit = 1 << 63
        for _ in range(25):
            a, b, op = r.randrange(10 ** r.randint(1, 18)), r.randrange(10 ** r.randint(1, 18)), r.choice("+-*/")
            m.type(f"c{a}{op}{b}=")
            m.settled(0.03)
            f = fields(self.saved(m))
            value = a // b if op == "/" and b else {"+": a + b, "-": a - b, "*": a * b, "/": limit}[op]
            self.assertEqual(f["failed"], int(not -limit <= value < limit), (a, op, b))
            if not f["failed"]:
                self.assertEqual(f["entry"], value, (a, op, b))
        m.type("c12/0=")
        self.assertEqual(fields(self.saved(m))["failed"], 1)
        self.same_after_reset(m)
        for x, y in ((0, 0), (1, 1), (3, 3), (2, 2), (2, 3)):  # 7 5 + 3 =
            m.click(187 + 4 + 30 * x + 13, 23 + 34 + 17 * y + 6)
        self.assertEqual(fields(self.saved(m))["entry"], 78)
        self.same_after_reset(m)

    def test_notes(self):
        m = self.boot()
        for n in range(1, 8):
            m.click(200, 133 + 16 + 10 * n + 4)
            m.key("tab")
            m.key("tab")
            m.type(f"nota {n + 1}")
            m.settled(0.03)
            while fields(self.disk())["order"][2] != 0:
                m.key("tab")
                m.settled(0.03)
                self.saved(m)
            m.type("!")
        self.saved(m)
        m.settled()
        image = self.disk()
        self.assertEqual(disk.read(image, 0), disk.WELCOME)
        self.assertEqual(fields(image)["note"], 7)
        self.assertIn(b"!", disk.read(image, 7))
        self.same_after_reset(m)
        m.click(200, 133 + 16 + 4)
        self.assertEqual(fields(self.saved(m))["note"], 0)
        self.same_after_reset(m)

    def test_windows_a(self):
        self.windows(6)

    def test_windows_b(self):
        self.windows(9)

    def windows(self, seed):
        """Arrastrar, solapar y sacar por los bordes: el repintado parcial es exacto."""
        m = self.boot()
        r = random.Random(seed)
        m.key("tab")
        self.saved(m)  # desde aquí el disco dice dónde está cada ventana
        for _ in range(7):
            f = fields(self.disk())
            app = f["order"][2] if r.random() < 0.3 else r.randrange(3)
            while fields(self.disk())["order"][2] != app:
                m.key("tab")
                m.settled(0.03)
                self.saved(m)
            x, y = fields(self.disk())["windows"][app]
            x, y = max(x, 0) + 5, y + 4
            m.move(x, y)
            m.button(True)
            tx, ty = r.randrange(WIDTH), r.randrange(HEIGHT)
            for i in range(1, 9):
                m.move(x + (tx - x) * i // 8, y + (ty - y) * i // 8)
                if i % 3 == 0:
                    m.settled(0)
            m.button(False)
            f = fields(self.saved(m))
            wx, wy = f["windows"][app]
            self.assertTrue(-160 < wx <= WIDTH - 24 and 14 <= wy <= HEIGHT - 12, f)
            self.same_after_reset(m)
            for _ in range(3):  # sube cada una solo con el teclado: lo tapado debe aparecer
                m.key("tab")
                self.saved(m)
                self.same_after_reset(m)
        self.assertEqual(set(m.serial), {ord("D")})
        from machine import png
        (SCREENS / "ventanas.png").write_bytes(png(m.settled(), 2))

    def test_relative_mouse(self):
        m = self.boot(pointer="mouse")
        for _ in range(2):
            m.qmp("input-send-event", events=[{"type": "rel", "data": {"axis": "x", "value": 40}},
                                              {"type": "rel", "data": {"axis": "y", "value": -46}}])
            time.sleep(0.02)
        for _ in range(100):  # la rueda también es un movimiento, pero no del puntero
            m.send({"type": "btn", "data": {"button": "wheel-down", "down": True}})
        m.button(True)
        m.button(False)
        self.assertEqual(fields(self.saved(m))["order"][2], 1)

    def test_pointer_is_hardware(self):
        log = self.work / "log"
        m = self.boot(extra=["-trace", "virtio_gpu_*", "-D", str(log)])
        before = log.read_text().count("\n")
        for i in range(10):
            m.move(30 * i, 20 * i)
            m.settled(0.01)
        lines = log.read_text().splitlines()[before:]
        self.assertTrue(any("cursor" in l for l in lines))
        self.assertFalse([l for l in lines if "cmd" in l], "mover el ratón no debe repintar")


class Game(Case):
    NAMES = "x y vx vy paddle push lives score speed".split()

    def play(self, **options):
        self.gdb = str(self.work / "gdb")
        m = self.boot(extra=["-chardev", f"socket,path={self.gdb},server=on,wait=off,id=g", "-gdb", "chardev:g"], **options)
        self.at = m.symbol("game_state")
        return m

    def state(self, m):
        w = m.words(self.at, 11)
        values = struct.unpack("<9i", struct.pack("<9I", *w[2:]))
        return dict(zip(self.NAMES, values), bricks=w[0] | w[1] << 32)

    def put(self, m, **changes):
        """Cambia la partida desde fuera, entre dos pasos."""
        s = {**self.state(m), **changes}
        data = struct.pack("<Q9i", s["bricks"], *(s[n] for n in self.NAMES))
        Gdb(self.gdb).write(self.at - 0x40000000 + 0xa00000, data)

    def until(self, m, condition, timeout=8):
        deadline = time.monotonic() + timeout
        while not condition(s := self.state(m)):
            self.assertLess(time.monotonic(), deadline, s)
            time.sleep(0.003)
        return s

    def draw(self, s):
        """La pantalla que corresponde a ese estado, sin los textos."""
        rows = [[DESK] * WIDTH for _ in range(HEIGHT)]

        def box(x, y, w, h, color):
            for r in rows[max(y, 0):y + h]:
                r[max(x, 0):x + w] = [color] * len(r[max(x, 0):x + w])
        for i in range(60):
            if s["bricks"] >> i & 1:
                box(i % 10 * 32 + 1, i // 10 * 12 + 1, 30, 10, DIM if i // 10 % 2 else ACCENT)
        box(s["paddle"], 222, 48, 5, ACCENT)
        box(s["x"], s["y"], 5, 5, ACCENT)
        return b"".join(b"".join(r) for r in rows)

    def same(self, m):
        """Detiene la máquina y compara. Puede caer entre mover la bola y pintarla: entonces
        se repite; un resto en la pantalla no se arregla solo."""
        for _ in range(12):
            m.qmp("stop")
            s, now = self.state(m), m.screen()
            wanted = self.draw(s)
            m.qmp("cont")
            wrong = [y for y in range(12, HEIGHT) if now[y * WIDTH * 3:(y + 1) * WIDTH * 3] != wanted[y * WIDTH * 3:(y + 1) * WIDTH * 3]
                     and not (s["vy"] == 0 and 150 <= y < 157)]
            if not wrong:
                return s
            time.sleep(0.01)
        self.fail(f"filas {wrong} con {s}")

    def test_play(self):
        """Una partida con ratón y flechas: cada instante se ve lo que dice el estado."""
        m = self.play()
        windows = m.settled()
        m.key("f12")
        s = self.until(m, lambda s: s["bricks"])
        self.assertEqual((s["lives"], s["score"], s["bricks"], s["vy"]), (3, 0, (1 << 60) - (1 << 10), 0))
        self.same(m)
        m.key("spc")
        r = random.Random(6)
        end, checked = time.monotonic() + 12, 0
        while time.monotonic() < end:
            s = self.state(m)
            if s["vy"] == 0:
                m.key("spc")
            m.move(min(max(s["x"] + r.randrange(-18, 23), 0), WIDTH - 1), r.randrange(HEIGHT))
            if r.random() < 0.05:
                s = self.same(m)
                checked += 1
                self.assertEqual(s["score"], 50 - s["bricks"].bit_count())
        self.assertGreater(checked, 10)
        self.assertGreater(s["score"], 3)
        SCREENS.mkdir(parents=True, exist_ok=True)
        from machine import png
        (SCREENS / "juego.png").write_bytes(png(m.screen(), 2))
        m.key("f12")
        self.assertEqual(m.settled(), windows)
        left = self.state(m)
        time.sleep(0.2)
        self.assertEqual(self.state(m), left)  # fuera del juego no corre
        m.key("f12")
        self.until(m, lambda s: s != left)
        self.assertGreaterEqual(self.same(m)["score"], left["score"])

    def test_rules(self):
        m = self.play()
        m.key("f12")
        self.until(m, lambda s: s["bricks"])
        # La pala no sale de la pantalla, ni con el ratón ni con las flechas.
        for x, wanted in ((0, 0), (WIDTH - 1, WIDTH - 48)):
            m.move(x, 100)
            self.until(m, lambda s: s["paddle"] == wanted and s["x"] == wanted + 21)
            self.same(m)
        m.key("left", True)
        self.until(m, lambda s: s["paddle"] == 0)
        m.key("left", False)
        m.key("right", True)
        self.until(m, lambda s: s["paddle"] == WIDTH - 48)
        m.key("right", False)
        self.same(m)
        # El último ladrillo da paso a otro nivel, más rápido.
        m.key("spc")
        self.until(m, lambda s: s["vy"])
        self.put(m, bricks=1 << 54, x=4 * 32 + 14, y=100, vx=0, vy=-3, score=49)
        s = self.until(m, lambda s: s["score"] == 50 and s["vy"] == 0)
        self.assertEqual((s["speed"], s["bricks"], s["lives"]), (4, (1 << 60) - (1 << 10), 3))
        self.same(m)
        # El sitio de la pala donde da la bola decide hacia dónde sale.
        for offset, vx in ((-4, -3), (21, 0), (46, 3)):
            m.move(160, 100)
            m.key("spc")
            self.until(m, lambda s: s["vy"] and s["paddle"] == 136)
            self.put(m, x=136 + offset, y=205, vx=0, vy=3)
            s = self.until(m, lambda s: s["vy"] < 0)
            self.assertEqual(s["vx"], vx)
        # Sin vidas se acaba; otra tecla empieza de cero.
        self.put(m, lives=1, x=300, y=230, vx=0, vy=3)
        self.until(m, lambda s: s["lives"] == 0 and s["vy"] == 0)
        self.same(m)
        m.key("spc")
        s = self.until(m, lambda s: s["lives"] == 3 and s["bricks"].bit_count() == 50)
        self.assertEqual((s["score"], s["speed"]), (0, 3))
        self.same(m)
        self.assertEqual(m.serial, b"D")

    def test_leaves_notes_alone(self):
        """Entrar guarda en el acto; jugar no toca la sesión ni la nota; salir la deja igual."""
        for full in (False, True):
            with self.subTest(full=full):
                self.image.write_bytes(disk.new(b"".join(b"linea %d\n" % i for i in range(60))))
                m = self.boot()
                if full:
                    m.key("f11")
                    for _ in range(31):
                        m.key("down")
                m.type("hola")
                m.key("f12")
                m.handled()
                saved = self.disk()
                self.assertIn(b"hola", disk.read(saved, 0))
                m.type("abc ")
                for name in ("ret", "tab", "f11", "f2", "backspace", "left", "right", "down"):
                    m.key(name)
                m.click(60, 60)
                time.sleep(0.7)
                self.assertEqual(self.disk(), saved)
                m.key("f12")
                m.settled()
                self.assertEqual(self.disk(), saved)
                m.type("!")
                (self.same_after_reset_full if full else self.same_after_reset)(m)
                self.assertIn(b"hola!", disk.read(self.disk(), 0))
                m.stop()

    def test_without_saving(self):
        """Si no se puede guardar se juega igual, y al salir el aviso sigue ahí."""
        m = self.boot(image=f"{self.image},readonly=on")
        m.type("a")
        self.saved(m)
        failed = m.settled(0.1)
        m.key("f12")
        m.handled()
        self.assertEqual(pixel(m.settled(0.02), 5, 18), DIM)
        m.key("f12")
        m.handled()
        self.wait_label(m, area(failed, *LABEL))
        self.assertEqual(m.settled(0.1), failed)

    def test_retries_after_playing(self):
        """Si el disco falla justo al entrar, lo escrito se guarda solo al salir."""
        rules = self.work / "rules"
        rules.write_text('[inject-error]\nevent = "write_aio"\nerrno = "5"\nonce = "on"\n')
        m = self.boot(image=f"blkdebug:{rules}:{self.image},werror=report")
        m.type("a")
        m.key("f12")
        m.handled()
        time.sleep(0.7)
        self.assertEqual(disk.read(self.disk(), 0), disk.WELCOME)
        m.key("f12")
        self.wait_label(m, self.reference_label())
        self.assertEqual(disk.read(self.disk(), 0), b"a" + disk.WELCOME)


class Chip(Case):
    def run_program(self, program, **options):
        """Arranca con ese programa en la nota abierta y lo ejecuta con F5."""
        self.image.write_bytes(disk.new(disk.program(program) if isinstance(program, bytes) else program.encode()))
        m = self.boot(**options)
        m.key("f5")
        m.handled()
        self.at = m.symbol("chip_state")
        self.memory = m.symbol("disk.text_storage")
        return m

    def state(self, m):
        w = struct.pack("<16I", *m.words(self.at, 16))
        return {"v": list(w[:16]), "stack": struct.unpack_from("<16H", w, 16), "pc": struct.unpack_from("<H", w, 48)[0],
                "i": struct.unpack_from("<H", w, 50)[0], "sp": w[56], "delay": w[57]}

    def until(self, m, condition, timeout=10):
        deadline = time.monotonic() + timeout
        while not condition(s := self.state(m)):
            self.assertLess(time.monotonic(), deadline, s)
            time.sleep(0.005)
        return s

    def screen_of(self, rows):
        color = lambda y, x: ACCENT if 40 <= y < 200 and rows[(y - 40) // 5] >> 63 - x // 5 & 1 else PANEL if 40 <= y < 200 else DESK
        return b"".join(b"".join(color(y, x) for x in range(WIDTH)) for y in range(HEIGHT))

    def compare(self, seed):
        program = random_program(random.Random(seed))
        wanted = Chip8(program)
        while wanted.step():
            pass
        m = self.run_program(program)
        s = self.until(m, lambda s: s["pc"] == wanted.pc)
        time.sleep(0.1)
        s = self.until(m, lambda s: s["pc"] == wanted.pc)
        self.assertEqual((s["v"], s["i"], s["sp"]), (wanted.v, wanted.i, 0))
        memory = struct.pack("<1024I", *m.words(self.memory, 1024))
        self.assertEqual([hex(a) for a in range(4096) if memory[a] != wanted.memory[a]], [])
        self.assertEqual(m.settled(), self.screen_of(wanted.rows()))
        m.stop()

    def test_against_reference_a(self):
        for seed in range(3):
            self.compare(seed)

    def test_against_reference_b(self):
        for seed in range(3, 6):
            self.compare(seed)

    def test_keys_and_clock(self):
        # V1: cuántas veces se ve pulsada la tecla 7 · V2: tecla que se espera · V3: azar
        m = self.run_program(bytes.fromhex("F20A 6007 6100 E09E 1206 7101 E0A1 120C 643C F415 F407 3400 1214 650A C30F 121C"))
        self.assertEqual(self.state(m)["pc"] & ~2, 0x200)
        m.key("v", True)
        time.sleep(0.1)
        self.assertEqual(self.state(m)["pc"] & ~2, 0x200)  # vale al soltarla
        m.key("v", False)
        self.assertEqual(self.until(m, lambda s: s["pc"] in (0x206, 0x208))["v"][2], 0xF)
        m.key("a", True)
        self.until(m, lambda s: s["v"][1] == 1)
        time.sleep(0.1)
        self.assertEqual(self.state(m)["v"][4], 0)  # no pasa de EXA1 mientras está pulsada
        m.key("a", False)
        begin = time.monotonic()
        self.until(m, lambda s: s["v"][5] == 10)
        self.assertGreater(time.monotonic() - begin, 0.8)  # 60 pasos de reloj
        seen = set()
        for _ in range(100):
            seen.add(self.state(m)["v"][3])
            time.sleep(0.008)
        self.assertTrue(8 < len(seen) and max(seen) < 16, seen)

    def test_garbage_is_contained(self):
        """Ejecutar basura no toca el disco ni el resto del sistema."""
        r = random.Random(9)
        for title in range(6):
            program = r.randbytes(1900)
            m = self.run_program(program)
            saved = self.disk()
            for name in ("a", "tab", "f2", "f11", "ret", "up", "x"):
                m.key(name)
            m.click(100, 25)
            time.sleep(0.8)
            m.key("f5")
            m.handled()
            self.assertEqual(self.disk(), saved)
            self.assertEqual(m.serial, b"D")
            m.type("q")
            self.assertEqual(disk.read(self.saved(m), 0), b"q" + disk.program(program))
            self.same_after_reset(m)
            m.stop()

    def test_hostile_programs(self):
        """Direcciones, llamadas y retornos fuera de su memoria se quedan dentro de ella."""
        for name, code in {"escribir en 64 KB": "6EFF AFFF FE1E FF55 FE33 1204", "leer 64 KB": "6EFF AFFF FE1E DEEF FE65 6EFF 1204",
                           "llamar sin fin": "7101 2200", "volver sin fin": "00EE", "salir por el final": "1FFE",
                           "saltar con V0": "60FF BFFF"}.items():
            with self.subTest(name):
                m = self.run_program(bytes.fromhex(code))
                at = m.symbol("disk.session_storage")
                session = m.words(at, 128)
                time.sleep(1.2)  # unas 700 instrucciones
                self.assertEqual(m.words(at, 128), session)
                self.assertEqual(m.serial, b"D")
                m.key("esc")
                m.type("q")
                self.assertEqual(disk.read(self.saved(m), 0), b"q" + disk.program(bytes.fromhex(code)))
                self.same_after_reset(m)
                self.assertEqual(m.serial, b"DD")
                m.stop()

    def test_old_key_does_not_count(self):
        """Una tecla de antes no vale para la espera que llega después."""
        m = self.run_program(bytes.fromhex("611E F115 F107 3100 1204 F20A 120C"))
        m.key("q")
        self.until(m, lambda s: s["pc"] & ~2 == 0x208 or s["pc"] == 0x20A)
        time.sleep(0.7)
        self.assertIn(self.state(m)["pc"], (0x20A, 0x20C))
        self.assertEqual(self.state(m)["v"][2], 0)
        m.key("e")
        self.until(m, lambda s: s["v"][2] == 6)

    def test_example(self):
        text = (ROOT / "programas/lluvia.txt").read_text()
        m = self.run_program(text)
        held, best = None, 0
        end = time.monotonic() + 12
        while time.monotonic() < end:
            v = self.state(m)["v"]
            best = max(best, v[4])
            away = v[8] - 3 - v[7]
            wanted = None if -4 <= away <= 2 else "a" if away < 0 else "d"
            if wanted != held:
                for name, down in ((held, False), (wanted, True)):
                    if name:
                        m.key(name, down)
                held = wanted
        self.assertGreaterEqual(best, 3)
        SCREENS.mkdir(parents=True, exist_ok=True)
        from machine import png
        (SCREENS / "chip8.png").write_bytes(png(m.screen(), 2))
        m.key("esc")
        self.same_after_reset(m)

    def test_note_survives(self):
        """Lo que se acaba de escribir se guarda antes de prestar la memoria, también a
        pantalla completa; y al volver se sigue escribiendo donde se estaba."""
        for full in (False, True):
            with self.subTest(full=full):
                self.image.write_bytes(disk.new(b"\n6001 120" + b"\n# relleno" * 40))
                m = self.boot()
                if full:
                    m.key("f11")
                m.type("# mio")
                m.key("f5")
                m.handled()
                self.until_running(m, b"\x60\x01\x12\x00")
                m.key("f5")
                m.type("!")
                text = disk.read(self.saved(m), 0)
                self.assertTrue(text.startswith(b"# mio!\n6001 120"), text[:30])
                self.assertEqual(len(text), 9 + 400 + 6)
                (self.same_after_reset_full if full else self.same_after_reset)(m)
                m.stop()

    def until_running(self, m, program):
        at = m.symbol("disk.text_storage") + 0x200
        deadline = time.monotonic() + 5
        while struct.pack("<I", *m.words(at, 1)) != program:
            self.assertLess(time.monotonic(), deadline)

    def test_refuses(self):
        """No hace nada con una nota que no es un programa, ni si no puede guardarla."""
        m = self.boot()
        before = m.settled()
        m.key("f5")
        m.handled()
        self.assertEqual(m.settled(), before)
        m.stop()
        self.image.write_bytes(disk.new(b" 6001 1202"))
        m = self.boot(image=f"{self.image},readonly=on")
        m.type("#")
        m.key("f5")
        m.handled()
        m.type("1")
        m.settled(0.1)
        at = m.symbol("disk.text_storage")
        self.assertEqual(struct.pack("<3I", *m.words(at, 3)), b"#1 6001 1202")

    def test_from_the_game(self):
        """F12 y F5 salen siempre al escritorio, no saltan de uno a otro."""
        m = self.run_program(bytes.fromhex("6001 1202"))
        m.key("f12")
        m.handled()
        self.same_after_reset(m)
        m.key("f12")
        m.key("f5")
        m.handled()
        self.same_after_reset(m)


class Disorder(Case):
    """Dispositivos que terminan las peticiones en otro orden: VirtIO lo permite."""

    def boot_with(self, **sockets):
        m = Machine(arguments=devices.arguments(command(disk=self.image), **sockets))
        self.addCleanup(lambda: m.process.poll() is None and m.stop())
        m.own = True
        return m

    def work_out(self, m):
        """Un rato de todo: escribir, desplazar, cambiar de ventana, arrastrar y borrar."""
        r = random.Random(14)
        for i in range(120):
            m.type(r.choice("abc def\n"))
            if i % 10 == 0:
                m.handled()
        for name in ["up"] * 25 + ["down"] * 25 + ["tab"] * 4 + ["f11"] + ["up"] * 30 + ["f11", "backspace"]:
            m.key(name)
            if r.random() < 0.2:
                m.handled()
        m.move(60, 27)
        m.button(True)
        for i in range(20):
            m.move(60 + 3 * i, 27 + 2 * i)
        m.button(False)
        m.type("fin")
        return self.saved(m)

    def test_gpu(self):
        path = str(self.work / "gpu")
        gpu = devices.Gpu(path, seed=3)
        m = self.boot_with(gpu=path)
        m.screen = gpu.picture
        m.wait_serial(b"D")
        r = random.Random(16)
        for _ in range(12):  # el ratón se para de golpe y el puntero acaba donde él
            for _ in range(12):
                x, y = r.randrange(320), r.randrange(240)
                m.move(x, y)
                time.sleep(0.001)
            deadline = time.monotonic() + 5
            while gpu.pointer != (x, y):
                self.assertLess(time.monotonic(), deadline, (gpu.pointer, (x, y)))
                time.sleep(0.005)
        saved = self.work_out(m)
        self.wait_label(m, self.reference_label())
        seen = m.settled(0.2)
        self.assertEqual(gpu.errors, [])
        self.assertGreater(gpu.disordered, 100)
        self.assertEqual(m.serial, b"D")
        m.stop()
        self.image.write_bytes(disk.new())
        m = self.boot()
        self.assertEqual(disk.read(self.work_out(m), 0), disk.read(saved, 0))
        self.wait_label(m, self.reference_label())
        self.assertEqual(seen, m.settled())

    def test_keyboard(self):
        path = str(self.work / "keyboard")
        self.image.write_bytes(disk.new(b""))
        keyboard = devices.Keyboard(path, seed=4)
        m = self.boot_with(keyboard=path)
        m.wait_serial(b"D")
        codes = dict(zip("qwertyuiop", range(16, 26))) | dict(zip("asdfghjkl", range(30, 39))) | {" ": 57}
        r = random.Random(15)
        text = "".join(r.choice(list(codes)) for _ in range(500))
        for i in range(0, 500, 5):
            keyboard.press(*(codes[c] for c in text[i:i + 5]))
        keyboard.press(60)  # F2
        deadline = time.monotonic() + 10
        while disk.read(self.disk(), 0).decode() != text:
            self.assertLess(time.monotonic(), deadline, disk.read(self.disk(), 0))
            time.sleep(0.02)
        self.assertEqual(keyboard.errors, [])
        self.assertGreater(keyboard.disordered, 100)
        self.assertEqual(m.serial, b"D")

    def test_both_pending(self):
        """Teclado y ratón entregan antes de que el sistema despierte. VirtIO no dice cuál fue
        antes: se atiende siempre primero el mismo, cada uno en su orden y sin perder nada."""
        seen = set()
        for first in ("keyboard", "mouse"):  # quién entrega y avisa primero no cambia nada
            self.image.write_bytes(disk.new(b""))
            paths = {name: str(self.work / (name + first)) for name in ("keyboard", "mouse")}
            inputs = {name: devices.Keyboard(path, seed=5) for name, path in paths.items()}
            m = self.boot_with(**paths)
            m.own = False  # preguntar a QEMU por estas colas las desconectaría
            m.wait_serial(b"D")
            m.settled(0.2)
            both = sorted(inputs.values(), key=lambda d: d is not inputs[first])
            for d in both:
                d.quiet = True
            point = lambda x, y: [(3, 0, -(-x * 32768 // 320)), (3, 1, -(-y * 32768 // 240))]
            work = {
                "keyboard": [e for code in (30, 48, 46) for e in ((1, code, 1), (1, code, 0))],  # abc
                # Arrastra la nota, la suelta y pulsa en la calculadora. Las teclas van a la
                # nota: el teclado, que es el primer dispositivo, se atiende antes.
                "mouse": [*point(60, 27), (1, 0x110, 1), *point(80, 47), (1, 0x110, 0),
                          *point(230, 27), (1, 0x110, 1), (1, 0x110, 0), *point(150, 150)],
            }
            for name in sorted(work, key=lambda n: n != first):
                inputs[name].send(*work[name])
            deadline = time.monotonic() + 5
            while any(d.pending for d in both):
                self.assertLess(time.monotonic(), deadline, [(d.pending, d.errors, d.free) for d in both])
                time.sleep(0.005)
            both[0].notify()
            time.sleep(0.05)
            for d in both:
                d.quiet = False
                d.notify()
            inputs["keyboard"].press(60)  # F2
            deadline = time.monotonic() + 10
            while disk.read(self.disk(), 0) != b"abc":
                self.assertLess(time.monotonic(), deadline, disk.read(self.disk(), 0))
                time.sleep(0.02)
            self.assertEqual([d.errors for d in both], [[], []])
            state = fields(self.disk())
            self.assertEqual(state["order"][2], 1)  # la calculadora, delante
            seen.add(str(state["windows"]))
            seen.add(m.settled(0.2))
            m.stop()
        self.assertEqual(len(seen), 2, seen)  # las mismas ventanas y la misma pantalla


class SlowDisk(Case):
    """Un disco que tarda un segundo por escritura: lo que llega entre tanto no se pierde."""

    def stalled(self):
        m = self.boot(image=f"{self.image},throttling.iops-write=1")
        m.type("a")
        m.key("f2")
        return m

    def still(self, m):
        """Ya está todo recogido y el disco sigue sin terminar."""
        m.drain()
        self.assertEqual(disk.read(self.disk(), 0), disk.WELCOME)

    def test_burst(self):
        """24 teclas durante la espera: antes cabían 8."""
        m = self.stalled()
        m.type("bcdefghijklmnop")  # con F2, 16 teclas
        self.still(m)
        m.type("qrstuvw")
        self.assertEqual(disk.read(self.disk(), 0), disk.WELCOME)
        m.drain()
        self.assertEqual(disk.read(self.saved(m), 0), b"abcdefghijklmnopqrstuvw" + disk.WELCOME)

    def test_order(self):
        """Clics y teclas van por colas distintas, pero cada tecla va a la ventana del clic
        anterior a ella y no a la del siguiente."""
        m = self.stalled()
        for x, c in ((200, "7"), (15, "x"), (200, "8"), (15, "y")):
            m.click(x, 27)
            m.type(c)
        self.still(m)
        image = self.saved(m)
        self.assertEqual(disk.read(image, 0), b"axy" + disk.WELCOME)
        self.assertEqual(fields(image)["entry"], 78)
        self.same_after_reset(m)

    def test_full_queue(self):
        """Con la cola común llena, lo demás espera en la de cada dispositivo: no se pierde ni
        una tecla ni el botón que se suelta."""
        m = self.stalled()
        m.type("bcdefghijklmnop")  # con F2, los 32 sucesos que caben
        self.still(m)
        for name in "qrstuvw":
            for down in (True, False):
                m.qmp("input-send-event", events=[{"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": name}}}])
        at = lambda x, y: [{"type": "abs", "data": {"axis": "x", "value": -(-x * 32768 // WIDTH)}},
                           {"type": "abs", "data": {"axis": "y", "value": -(-y * 32768 // HEIGHT)}}]
        for events in (at(230, 27), [True], [False], at(150, 150)):
            m.qmp("input-send-event", events=events if len(events) == 2 else
                  [{"type": "btn", "data": {"button": "left", "down": events[0]}}])
        self.assertEqual(disk.read(self.disk(), 0), disk.WELCOME)
        m.drain()
        image = self.saved(m)
        self.assertEqual(disk.read(image, 0), b"abcdefghijklmnopqrstuvw" + disk.WELCOME)
        self.assertEqual(fields(image)["order"][2], 1)
        self.assertEqual(fields(image)["windows"], [(10, 23), (187, 23), (187, 133)])


class Durability(Case):
    def test_autosave(self):
        m = self.boot()
        m.type("auto")
        deadline = time.monotonic() + 10
        while not disk.read(self.disk(), 0).startswith(b"auto") and time.monotonic() < deadline:
            time.sleep(0.02)
        m.stop()
        self.assertTrue(disk.read(self.disk(), 0).startswith(b"auto"))

    def test_order_of_writes(self):
        """Guardar no toca ni un sector de los que usa la sesión anterior."""
        m = self.boot()
        for i in range(6):
            before = self.disk()
            m.type("abc")
            m.settled()
            after = self.saved(m)
            changed = {s for s in range(len(after) // 512) if before[s * 512:s * 512 + 512] != after[s * 512:s * 512 + 512]}
            session = {disk.sessions(after)[-1][1]}
            partial = bytearray(before)
            for s in changed - session:  # corte justo antes de escribir la sesión
                partial[s * 512:s * 512 + 512] = after[s * 512:s * 512 + 512]
            torn = bytearray(after)
            s = session.copy().pop()
            torn[s * 512 + 100:s * 512 + 512] = before[s * 512 + 100:s * 512 + 512]  # sesión a medias
            for image in (partial, torn):
                self.assertEqual(disk.read(image, 0), disk.read(before, 0))

    def test_power_cuts(self):
        r = random.Random(7)
        text = ""
        for i in range(12):
            before = disk.read(self.disk(), 0)
            m = self.boot()
            for _ in range(r.randint(1, 8)):
                m.type(r.choice("abcdef"))
                m.key("f2")
            time.sleep(r.random() * 0.02)
            m.stop()
            after = disk.read(self.disk(), 0)  # falla si la nota no coincide con su suma
            self.assertGreaterEqual(len(after), len(before))
            self.assertTrue(after.endswith(disk.WELCOME))

    def test_damaged_copy(self):
        """Con la copia vigente rota se usa la anterior."""
        m = self.boot()
        m.type("uno")
        first = self.saved(m)
        m.type("dos")
        self.saved(m)
        m.stop()
        image = self.disk()
        image[disk.sessions(image)[-1][1] * 512 + 50] ^= 1
        self.assertEqual(disk.read(image, 0), disk.read(first, 0))
        self.image.write_bytes(image)
        m = self.boot()
        m.type("+")
        self.assertEqual(disk.read(self.saved(m), 0), b"uno+" + disk.WELCOME)

    def test_damaged_note(self):
        """Una nota dañada se avisa y no se sobrescribe por abrirla."""
        image = self.disk()
        slot = disk.NOTE.unpack_from(disk.sessions(image)[-1][2], 8)[2]
        image[disk.place(0, slot) + 5] ^= 1
        good = self.boot()
        normal = good.settled()
        good.stop()
        self.image.write_bytes(image)
        missing = self.boot(image=None).settled()
        m = self.boot()
        s = m.settled(0.8)
        label, page = (260, 0, 320, 14), (10, 37, 174, 230)
        self.assertNotIn(area(s, *label), (area(normal, *label), area(missing, *label)))
        self.assertEqual(area(s, *page), area(missing, *page))  # vacía, no con el texto dañado
        m.stop()
        self.assertEqual(self.disk(), image)

    def test_hostile_session(self):
        """Suma correcta y contenido absurdo: arranca igual."""
        r = random.Random(8)
        for _ in range(12):
            image = self.disk()
            serial, copy, s = disk.sessions(image)[-1]
            s = bytearray(r.randbytes(512))
            if r.random() < 0.5:
                s[:] = b"\xff" * 512
            image[copy * 512:copy * 512 + 512] = disk.seal(bytes(s), serial + 2)
            self.image.write_bytes(image)
            m = self.boot()
            m.type("a\n")
            m.key("tab")
            m.type("1+1=")
            m.key("tab")
            m.key("down")
            m.settled()
            self.assertEqual(m.serial, b"D")
            m.stop()
            self.image.write_bytes(disk.new())

    def test_hostile_order(self):
        """Un orden de ventanas imposible vuelve al de fábrica."""
        clean = self.boot()
        normal = clean.settled()
        clean.stop()
        for order in ((32, 1, 2), (2, 33, 0), (0, 0, 0), (255, 1, 2), (3, 1, 0)):
            image = self.disk()
            serial, copy, s = disk.sessions(image)[-1]
            s = s[:212] + bytes(order) + s[215:]
            image[copy * 512:copy * 512 + 512] = disk.seal(s, serial)
            self.image.write_bytes(image)
            m = self.boot()
            self.assertEqual(m.settled(), normal, order)
            m.stop()

    def test_write_error(self):
        """Si el disco falla al escribir se avisa y el texto sigue ahí para reintentar."""
        for failing in (1, 2):  # al escribir la nota y al escribir la sesión
            with self.subTest(failing):
                self.write_error(failing)

    def write_error(self, failing):
        self.image.write_bytes(disk.new())
        rules = self.work / "rules"
        rules.write_text('[set-state]\nevent = "write_aio"\nstate = "1"\nnew_state = "2"\n\n'
                         f'[inject-error]\nevent = "write_aio"\nstate = "{failing}"\nerrno = "5"\nonce = "on"\n')
        original = self.disk()
        m = self.boot(image=f"blkdebug:{rules}:{self.image},werror=report")
        m.type("a")
        waiting = m.settled()
        m.key("f2")
        m.handled()
        failed = m.settled(0.1)
        self.assertNotEqual(area(waiting, 260, 0, 320, 14), area(failed, 260, 0, 320, 14))
        self.assertEqual(disk.read(self.disk(), 0), disk.read(original, 0))
        retried = self.saved(m)
        self.assertEqual(disk.read(retried, 0), b"a" + disk.WELCOME)
        # El reintento tampoco pisa la nota de la que depende la sesión anterior.
        self.assertEqual(disk.read(original[:1024] + retried[1024:], 0), disk.WELCOME)
        m.stop()

    def test_error_leaves_full_screen(self):
        """A pantalla completa no hay letrero: si no se puede guardar, vuelven las ventanas."""
        m = self.boot(image=f"{self.image},readonly=on")
        m.type("a")
        self.saved(m)
        failed = m.settled(0.1)
        self.assertNotEqual(area(failed, *LABEL), self.reference_label())
        m.key("f11")
        m.type("b")
        m.key("f2")
        m.key("backspace")
        m.handled()
        self.wait_label(m, area(failed, *LABEL))
        self.assertEqual(area(m.settled(0.1), 180, 14, WIDTH, HEIGHT), area(failed, 180, 14, WIDTH, HEIGHT))

    def test_read_only(self):
        original = self.disk()
        m = self.boot(image=f"{self.image},readonly=on")
        m.type("a")
        m.key("f2")
        m.handled()
        self.assertEqual(m.serial, b"D")
        self.assertEqual(self.disk(), original)

    def test_fault_restarts(self):
        """Un salto a ninguna parte: vuelve a arrancar desde ROM con la sesión."""
        path = str(self.work / "gdb")
        m = self.boot(extra=["-chardev", f"socket,path={path},server=on,wait=off,id=g", "-gdb", "chardev:g"])
        m.type("antes")
        self.saved(m)
        before = m.settled()
        Gdb(path).jump(0x900000)
        m.key("shift")  # si dormía, una interrupción la despierta ya en la dirección mala
        m.wait_serial(b"DD")
        self.assertEqual(m.serial, b"DRD")
        self.assertEqual(m.settled(), before)
        m.type("!")
        self.assertTrue(disk.read(self.saved(m), 0).startswith(b"antes!"))


if __name__ == "__main__":
    unittest.main()
