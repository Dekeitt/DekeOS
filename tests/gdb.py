"""Lo justo del protocolo remoto de GDB para provocar un fallo en la máquina."""
import socket


class Gdb:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(path)

    def ask(self, text):
        data = text.encode()
        self.s.sendall(b"$" + data + b"#%02x" % (sum(data) & 255))
        reply = b""
        while not (len(reply) > 3 and reply[-3:-2] == b"#"):
            reply += self.s.recv(4096)
        self.s.sendall(b"+")
        return reply[reply.index(b"$") + 1:-3].decode()

    def write(self, address, data):
        """Escribe en la memoria con la máquina detenida y la suelta."""
        self.ask("?")
        assert self.ask(f"M{address:x},{len(data):x}:{data.hex()}") == "OK"
        assert self.ask("D") == "OK"
        self.s.close()

    def jump(self, address):
        """Detiene la CPU, cambia el contador de programa y la suelta."""
        self.ask("?")
        assert self.ask("P20=" + address.to_bytes(8, "little").hex()) == "OK"
        assert self.ask("D") == "OK"  # sin esperar la respuesta, la máquina puede quedar parada
        self.s.close()
