"""Una GPU y un teclado VirtIO que terminan las peticiones en desorden.

QEMU siempre las devuelve en el orden en que llegan, pero VirtIO no lo promete. Estos dos
hablan vhost-user con QEMU y ven la memoria de la máquina: devuelven cada petición cuando
quieren y, mientras no lo hacen, comprueban que el sistema no la toca."""
import mmap
import os
import random
import select
import socket
import struct
import threading
import time

WIDTH, HEIGHT = 320, 240
(GET_FEATURES, SET_MEM_TABLE, SET_VRING_NUM, SET_VRING_ADDR, SET_VRING_BASE, GET_VRING_BASE, SET_VRING_KICK, SET_VRING_CALL,
 SET_VRING_ERR, GET_PROTOCOL_FEATURES, GET_CONFIG) = 1, 5, 8, 9, 10, 11, 12, 13, 14, 15, 24
VERSION_1, PROTOCOL_FEATURES, CONFIG = 1 << 32, 1 << 30, 1 << 9


class Queue:
    size = desc = avail = used = kick = call = None
    seen = 0  # peticiones leídas
    returned = 0


class Device(threading.Thread):
    """Lo común: el protocolo con QEMU, la memoria compartida y las colas."""

    def __init__(self, path, seed):
        super().__init__(daemon=True)
        self.random = random.Random(seed)
        self.listener = socket.socket(socket.AF_UNIX)
        self.listener.bind(path)
        self.listener.listen()
        self.queues = {}
        self.regions = []
        self.errors = []
        self.disordered = 0  # peticiones devueltas antes que otra anterior
        self.lock = threading.RLock()
        self.start()

    def run(self):
        try:
            self.socket = self.listener.accept()[0]
            while True:
                kicks = {q.kick: q for q in self.queues.values() if q.kick is not None}
                ready = select.select([self.socket, *kicks], [], [], 0.002)[0]
                with self.lock:
                    for fd in ready:
                        if fd is not self.socket:
                            os.read(fd, 8)
                    if self.socket in ready and not self.message():
                        return
                    self.work()
        except (ConnectionError, OSError):
            pass  # la máquina se ha apagado
        except Exception as error:
            self.errors.append(repr(error))
            raise
        finally:
            self.listener.close()
            self.socket.close()

    def message(self):
        head, fds, _, _ = socket.recv_fds(self.socket, 12, 8)
        if len(head) < 12:
            return False
        kind, _, size = struct.unpack("<III", head)
        body = self.socket.recv(size, socket.MSG_WAITALL) if size else b""
        if kind == GET_FEATURES:
            self.reply(kind, struct.pack("<Q", VERSION_1 | PROTOCOL_FEATURES))
        elif kind == GET_PROTOCOL_FEATURES:
            self.reply(kind, struct.pack("<Q", CONFIG))
        elif kind == GET_CONFIG:
            self.reply(kind, body[:12] + bytes(len(body) - 12))
        elif kind == SET_MEM_TABLE:
            self.regions = []
            for i, fd in enumerate(fds):
                guest, length, user, offset = struct.unpack_from("<QQQQ", body, 8 + 32 * i)
                self.regions.append((guest, length, user, offset, mmap.mmap(fd, length + offset)))
        elif kind == GET_VRING_BASE:
            index, = struct.unpack_from("<I", body)
            self.reply(kind, struct.pack("<II", index, self.queues.pop(index).seen))
        elif kind in (SET_VRING_KICK, SET_VRING_CALL, SET_VRING_ERR):
            q = self.queue(body[0])
            if kind == SET_VRING_KICK:
                q.kick = fds[0]
            elif kind == SET_VRING_CALL:
                q.call = fds[0] if fds else None
        elif kind == SET_VRING_NUM:
            index, size = struct.unpack("<II", body)
            self.queue(index).size = size
        elif kind == SET_VRING_ADDR:
            index, _, desc, used, avail, _ = struct.unpack("<IIQQQQ", body)
            q = self.queue(index)
            q.desc, q.used, q.avail = (self.user(a) for a in (desc, used, avail))
        return True

    def reply(self, kind, body):
        self.socket.sendall(struct.pack("<III", kind, 5, len(body)) + body)

    def queue(self, index):
        return self.queues.setdefault(index, Queue())

    def user(self, address):
        """De dirección de QEMU a dirección física de la máquina."""
        return next(guest + address - user for guest, length, user, _, _ in self.regions if user <= address < user + length)

    def spot(self, address, size):
        for guest, length, _, offset, memory in self.regions:
            if guest <= address and address + size <= guest + length:
                return memory, address - guest + offset
        raise ValueError(f"dirección {address:#x} (+{size}) fuera de la memoria")

    def read(self, address, size):
        memory, at = self.spot(address, size)
        return memory[at:at + size]

    def write(self, address, data):
        memory, at = self.spot(address, len(data))
        memory[at:at + len(data)] = data

    def ready(self, q):
        return q.call is not None and None not in (q.size, q.desc, q.avail, q.used)

    def fetch(self, q):
        """Las peticiones nuevas: [número de descriptor]."""
        idx, = struct.unpack("<H", self.read(q.avail + 2, 2))
        new = []
        while q.seen != idx:
            new.append(struct.unpack("<H", self.read(q.avail + 4 + q.seen % q.size * 2, 2))[0])
            q.seen = q.seen + 1 & 0xFFFF
        return new

    def chain(self, q, head):
        parts = []
        while True:
            address, size, flags, following = struct.unpack("<QIHH", self.read(q.desc + head * 16, 16))
            parts.append((address, size, flags))
            if not flags & 1:
                return parts
            head = following

    def give_back(self, q, head, size=0):
        self.write(q.used + 4 + q.returned % q.size * 8, struct.pack("<II", head, size))
        q.returned = q.returned + 1 & 0xFFFF
        self.write(q.used + 2, struct.pack("<H", q.returned))

    def interrupt(self, q):
        if not self.read(q.avail, 1)[0] & 1:
            os.write(q.call, struct.pack("<Q", 1))


class Gpu(Device):
    """Obedece en orden, pero avisa de que ha terminado en cualquiera. Las órdenes del puntero
    las lee lo más tarde posible: justo antes de devolverlas."""

    def __init__(self, path, seed=0):
        self.resources = {}
        self.view = None
        self.pointer = None  # dónde está el puntero
        self.formed = False
        self.shown = [bytes(WIDTH * 4)] * HEIGHT
        self.flying = {0: [], 1: []}
        self.commands = 0
        super().__init__(path, seed)

    def work(self):
        for index, flying in self.flying.items():
            q = self.queues.get(index)
            if q is None or not self.ready(q):
                continue
            for head in self.fetch(q):
                if any(head == f["head"] for f in flying):
                    self.errors.append(f"cola {index}: se vuelve a pedir el descriptor {head}, aún en uso")
                parts = self.chain(q, head)
                self.commands += 1
                sources = [(a, n) for a, n, flags in parts if not flags & 2]
                data = b"".join(self.read(a, n) for a, n in sources)
                if index == 0:
                    sources += self.obey(data)
                    data = b"".join(self.read(a, n) for a, n in sources)
                flying.append({"head": head, "parts": parts, "sources": sources, "data": data,
                               "until": time.monotonic() + self.random.choice([0, 0, 0.001, 0.004, 0.03])})
            due = [f for f in flying if f["until"] <= time.monotonic()]
            self.random.shuffle(due)
            for f in due:
                now = b"".join(self.read(a, n) for a, n in f["sources"])
                if self.chain(q, f["head"]) != f["parts"] or now != f["data"]:
                    self.errors.append(f"cola {index}: el sistema ha cambiado una orden que la GPU aún no había devuelto")
                if index == 1:
                    self.point(now)
                self.disordered += f is not flying[0]
                flying.remove(f)
                for address, size, flags in f["parts"]:
                    if flags & 2:
                        # A veces dice que ha fallado: el sistema no lo mira, y no debe afectarle.
                        self.write(address, struct.pack("<I", self.random.choice([0x1100, 0x1200])) + bytes(size - 4))
                self.give_back(q, f["head"], 24)
            if due:
                self.interrupt(q)

    def point(self, data):
        kind, = struct.unpack_from("<I", data)
        self.pointer = struct.unpack_from("<II", data, 28)
        if kind == 0x300:
            self.formed = True
        elif kind != 0x301 or not self.formed:
            self.errors.append(f"orden del puntero {kind:#x} antes de darle forma")

    def obey(self, data):
        """Ejecuta una orden y devuelve qué más memoria ha leído."""
        kind, = struct.unpack_from("<I", data)
        if kind == 0x101:
            number, _, width, height = struct.unpack_from("<4I", data, 24)
            self.resources[number] = {"width": width, "rows": [bytearray(width * 4) for _ in range(height)]}
        elif kind == 0x106:
            number, count = struct.unpack_from("<II", data, 24)
            self.resources[number]["backing"] = [struct.unpack_from("<QI", data, 32 + 16 * i) for i in range(count)]
        elif kind == 0x103:
            x, y, w, h, _, number = struct.unpack_from("<6I", data, 24)
            self.view = (x, y, w, h, number)
        elif kind == 0x105:
            x, y, w, h, offset, number = struct.unpack_from("<4IQI", data, 24)
            resource = self.resources[number]
            read = []
            for row in range(h):
                spans = list(self.backing(resource, offset + row * resource["width"] * 4, w * 4))
                resource["rows"][y + row][x * 4:(x + w) * 4] = b"".join(self.read(a, n) for a, n in spans)
                read += spans
            return read
        elif kind == 0x104:
            x, y, w, h, number = struct.unpack_from("<5I", data, 24)
            left, top, _, _, seen = self.view
            if number == seen:
                for row in range(max(y, top), min(y + h, top + HEIGHT)):
                    self.shown[row - top] = bytes(self.resources[number]["rows"][row][left * 4:(left + WIDTH) * 4])
        else:
            self.errors.append(f"orden desconocida: {kind:#x}")
        return []

    def backing(self, resource, offset, size):
        for address, length in resource["backing"]:
            if offset < length and size:
                n = min(size, length - offset)
                yield address + offset, n
                offset, size = 0, size - n
            else:
                offset -= length if size else 0

    def picture(self):
        """Lo mismo que Machine.screen()."""
        with self.lock:
            rows = b"".join(self.shown)
        out = bytearray(WIDTH * HEIGHT * 3)
        out[0::3], out[1::3], out[2::3] = rows[2::4], rows[1::4], rows[0::4]
        return bytes(out)


class Keyboard(Device):
    """Escribe cada suceso en un búfer libre cualquiera, no en el siguiente."""

    def __init__(self, path, seed=0):
        self.free = []
        self.pending = []
        self.quiet = False  # entrega sin avisar
        super().__init__(path, seed)

    def work(self):
        q = self.queues.get(0)
        if q is None or not self.ready(q):
            return
        for head in self.fetch(q):
            if head in self.free:
                self.errors.append(f"se vuelve a ofrecer el descriptor {head}, aún en uso")
            self.free.append(head)
        sent = False
        while self.pending and self.free:
            i = self.random.randrange(len(self.free))
            self.disordered += i != 0
            head = self.free.pop(i)
            (address, _, _), = self.chain(q, head)
            self.write(address, struct.pack("<HHi", *self.pending.pop(0)))
            self.give_back(q, head, 8)
            sent = True
        if sent and not self.quiet:
            self.interrupt(q)

    def notify(self):
        with self.lock:
            self.interrupt(self.queues[0])

    def send(self, *events):
        """Sucesos (clase, código, valor), cada uno en su grupo."""
        with self.lock:
            for event in events:
                self.pending += [event, (0, 0, 0)]

    def press(self, *codes):
        with self.lock:
            for code in codes:
                for value in (1, 0):
                    self.pending += [(1, code, value), (0, 0, 0)]


def arguments(args, **sockets):
    """Cambia en la orden de QEMU los dispositivos que atienden esos conectores."""
    args = list(args)
    memory = args[args.index("-m") + 1]
    args[args.index("-machine") + 1] += ",memory-backend=ram"
    args += ["-object", f"memory-backend-memfd,id=ram,size={memory},share=on"]
    for name, (old, new) in {"gpu": ("virtio-gpu-device", "vhost-user-gpu"), "keyboard": ("virtio-keyboard-device", "vhost-user-input"),
                              "mouse": ("virtio-tablet-device", "vhost-user-input")}.items():
        if name in sockets:
            args[args.index(old)] = f"{new},chardev={name}"
            args[1:1] = ["-chardev", f"socket,id={name},path={sockets[name]}"]
    return args
