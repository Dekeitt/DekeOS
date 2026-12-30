"""Intérprete de CHIP-8 de referencia: claro antes que rápido, y escrito aparte del otro."""
FONT = bytes.fromhex("F0909090F02060202070F010F080F0F010F010F09090F01010F080F010F0F080F090F0F010204040"
                     "F090F090F0F090F010F0F090F09090E090E090E0F0808080F0E0909090E0F080F080F0F080F08080")


class Chip8:
    def __init__(self, program):
        self.memory = bytearray(4096)
        self.memory[:80] = FONT
        self.memory[0x200:0x200 + len(program)] = program
        self.v, self.i, self.pc, self.stack = [0] * 16, 0, 0x200, []

    def rows(self):
        return [int.from_bytes(self.memory[0xF00 + 8 * r:][:8], "little") for r in range(32)]

    def step(self):
        """Una instrucción. Devuelve False si salta a sí misma: ha terminado."""
        m, v = self.memory, self.v
        a, b = m[self.pc & 0xFFF], m[self.pc + 1 & 0xFFF]
        here, self.pc = self.pc, self.pc + 2
        kind, x, y, n = a >> 4, a & 15, b >> 4, b & 15
        address = x << 8 | b
        if (a, b) == (0x00, 0xE0):
            m[0xF00:] = bytes(256)
        elif (a, b) == (0x00, 0xEE):
            self.pc = self.stack.pop()
        elif kind == 1:
            self.pc = address
            return address != here
        elif kind == 2:
            self.stack.append(self.pc)
            self.pc = address
        elif kind == 3 and v[x] == b or kind == 4 and v[x] != b \
                or kind == 5 and v[x] == v[y] or kind == 9 and v[x] != v[y]:
            self.pc += 2
        elif kind == 6:
            v[x] = b
        elif kind == 7:
            v[x] = (v[x] + b) % 256
        elif kind == 8:
            p, q = v[x], v[y]
            value, flag = {0: (q, None), 1: (p | q, None), 2: (p & q, None), 3: (p ^ q, None),
                           4: (p + q, p + q > 255), 5: (p - q, p >= q), 6: (p // 2, p % 2),
                           7: (q - p, q >= p), 14: (p * 2, p > 127)}[n]
            v[x] = value % 256
            if flag is not None:
                v[15] = int(flag)
        elif kind == 0xA:
            self.i = address
        elif kind == 0xB:
            self.pc = address + v[0]
        elif kind == 0xD:
            left, top, rows, hit = v[x] % 64, v[y] % 32, self.rows(), 0
            for k in range(n):
                for bit in range(8):
                    if m[self.i + k & 0xFFF] >> 7 - bit & 1 and left + bit < 64 and top + k < 32:
                        point = 1 << 63 - left - bit
                        hit |= rows[top + k] & point
                        rows[top + k] ^= point
            v[15] = int(hit != 0)
            m[0xF00:] = b"".join(r.to_bytes(8, "little") for r in rows)
        elif kind == 0xF and b == 0x1E:
            self.i = (self.i + v[x]) % 65536
        elif kind == 0xF and b == 0x29:
            self.i = v[x] % 16 * 5
        elif kind == 0xF and b == 0x33:
            for k, digit in enumerate(f"{v[x]:03}"):
                m[self.i + k & 0xFFF] = int(digit)
        elif kind == 0xF and b == 0x55:
            for k in range(x + 1):
                m[self.i + k & 0xFFF] = v[k]
        elif kind == 0xF and b == 0x65:
            for k in range(x + 1):
                v[k] = m[self.i + k & 0xFFF]
        return True


def random_program(r, length=800):
    """Aritmética, memoria, subrutinas y dibujo al azar, sin reloj ni teclas, que termina."""
    out = []
    calls = [0x200 + 2 * (length + 8 + 4 * k) for k in range(6)]
    for _ in range(length):
        x, y, n, b = r.randrange(16), r.randrange(16), r.randrange(16), r.randrange(256)
        out.append(r.choice([
            0x6000 | x << 8 | b, 0x7000 | x << 8 | b, 0x3000 | x << 8 | b, 0x4000 | x << 8 | b,
            0x5000 | x << 8 | y << 4, 0x9000 | x << 8 | y << 4,
            *[0x8000 | x << 8 | y << 4 | k for k in r.sample([0, 1, 2, 3, 4, 5, 6, 7, 14], 5)],
            0xA000 | r.randrange(0xA80, 0xD00), 0xA000 | r.randrange(80), 0xD000 | x << 8 | y << 4 | n,
            0xD000 | x << 8 | y << 4 | n, 0x2000 | r.choice(calls), 0xF033 | x << 8, 0xF055 | x << 8,
            0xF065 | x << 8, 0xF029 | x << 8, 0xF01E | x << 8] + [0x00E0] * (r.random() < 0.1)))
        if out[-1] & 0xF0FF in (0xF033, 0xF055, 0xF01E):  # lejos del programa y de la pantalla
            out[-1:] = [0xA000 | r.randrange(0xA80, 0xD00), out[-1]]
    del out[length:]
    out += [0x6000] * 7
    out.append(0x1000 | 0x200 + 2 * len(out))  # fin
    for k in range(6):
        out += [0x7000 | r.randrange(16) << 8 | r.randrange(256), 0xD001 | r.randrange(256) << 4,
                0x8004 | r.randrange(256) << 4, 0x00EE]
    return b"".join(op.to_bytes(2, "big") for op in out)
