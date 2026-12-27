"""QMP screendump: comparamos píxel a píxel ambas fases reales de VirtIO GPU."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import select
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib

WIDTH, HEIGHT = 320, 240


def expected(phase):
    # Oráculo independiente en Python; RGB de 3 bytes, no formato invitado.
    pixels = bytearray(WIDTH * HEIGHT * 3)

    def put(x, y, value):
        if 0 <= x < WIDTH and 0 <= y < HEIGHT:
            p = 3 * (y * WIDTH + x)
            pixels[p:p + 3] = value.to_bytes(3, 'big')

    def fill(x, y, w, h, value):
        for row in range(max(y, 0), min(y + h, HEIGHT)):
            for col in range(max(x, 0), min(x + w, WIDTH)):
                put(col, row, value)

    def line(x0, y0, x1, y1, value):
        # Bresenham entero, con endpoints dentro de la pantalla en la escena.
        dx, dy = abs(x1-x0), -abs(y1-y0)
        sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
        error = dx + dy
        while True:
            put(x0, y0, value)
            if (x0, y0) == (x1, y1):
                return
            twice = 2 * error
            if twice >= dy:
                error += dy
                x0 += sx
            if twice <= dx:
                error += dx
                y0 += sy

    letters = {
        'N': (17,25,25,21,19,19,17), 'A': (14,17,17,31,17,17,17),
        'O': (14,17,17,17,17,17,14), 'S': (15,16,16,14,1,1,30),
        'G': (14,17,16,23,17,17,15), 'F': (31,16,16,30,16,16,16),
        'X': (17,17,10,4,10,17,17),
    }

    def text(x, y, chars, value):
        for index, c in enumerate(chars):
            for row, bits in enumerate(letters[c]):
                for col in range(5):
                    if bits & 1 << (4-col):
                        fill(x+index*12+col*2, y+row*2, 2, 2, value)

    fill(0,0,320,240,0x101a2b)
    fill(0,0,320,48,0x172b42)
    fill(0,46,320,2,0x4ce0bc)
    text(16,16,"NANOOS",0xf0f6ff)
    text(268,16,"GFX",0x4ce0bc)
    fill(16,64,180,156,0x21364e)
    fill(24,72,164,140,0x0d1828)
    for i in range(5):
        line(24,88+i*24,187,88+i*24,0x21364e)
    line(24,211,187,72,0x4ce0bc)
    line(24,72,187,211,0x8e9dfc)
    fill(32,164,18,36,0x4ce0bc)
    fill(55,148,18,52,0x4ce0bc)
    # Representamos el resultado de la copia sin implementar el mismo algoritmo.
    fill(78,148,18,52,0x4ce0bc)
    fill(208,64,96,156,0x21364e)
    fill(216,72,80,40,0x4ce0bc)
    fill(216,120,80,40,0x8e9dfc)
    fill(216,168,80,44,0xf2bc68)
    fill(-8,232,40,16,0x4ce0bc)
    if phase == 2:
        fill(216,120,80,40,0x2cab85)
        line(242,140,252,149,0xf0f6ff)
        line(252,149,268,130,0xf0f6ff)
    return bytes(pixels)


def ppm(path):
    raw = Path(path).read_bytes()
    header = re.match(rb"P6\s+(\d+)\s+(\d+)\s+255\s", raw)
    if not header:
        raise ValueError(f"PPM inválido: {raw[:64]!r}")
    width, height = map(int, header.groups())
    data = raw[header.end():]
    if (width, height) != (WIDTH, HEIGHT) or len(data) != width*height*3:
        raise ValueError(f"PPM geometría {width}x{height}, {len(data)} B")
    return data


def png(data):
    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))
    rows = b"".join(b"\0" + data[i:i+WIDTH*3] for i in range(0,len(data),WIDTH*3))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR",struct.pack(">IIBBBBB",WIDTH,HEIGHT,8,2,0,0,0)) +
            chunk(b"IDAT",zlib.compress(rows,9)) + chunk(b"IEND",b""))


def smoke(image, memory):
    with tempfile.TemporaryDirectory(prefix="nano-gfx-") as work:
        qmp = str(Path(work) / "qmp.sock")
        command = [
            "qemu-system-aarch64", "-machine",
            "virt-8.2,virtualization=off,secure=off,gic-version=2", "-cpu", "cortex-a53",
            "-smp", "1", "-m", f"{memory}M", "-nic", "none",
            "-global", "virtio-mmio.force-legacy=false", "-device", "virtio-gpu-device",
            "-display", "none", "-monitor", "none", "-qmp", f"unix:{qmp},server=on,wait=off",
            "-serial", "stdio", "-no-reboot", "-kernel", image,
        ]
        proc = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, bufsize=0)
        output = bytearray()

        def until(token):
            deadline = time.monotonic() + 20
            while token not in output:
                if time.monotonic() >= deadline or len(output) > 65536:
                    raise RuntimeError(f"timeout {token!r}")
                if select.select([proc.stdout], [], [], 0.1)[0]:
                    data = os.read(proc.stdout.fileno(), 4096)
                    if not data:
                        raise RuntimeError("QEMU ended")
                    output.extend(data)
                    if b"BOOT ERROR" in output or b"FATAL EXCEPTION" in output:
                        raise RuntimeError("kernel error")

        try:
            until(b"GFX: send n for partial update")
            with socket.socket(socket.AF_UNIX) as sock:
                sock.settimeout(8)
                sock.connect(qmp)
                with sock.makefile("rwb") as stream:
                    greeting = json.loads(stream.readline())
                    assert "QMP" in greeting

                    def execute(name, args=None):
                        message = {"execute": name}
                        if args:
                            message["arguments"] = args
                        stream.write(json.dumps(message).encode() + b"\n")
                        stream.flush()
                        while True:
                            result = json.loads(stream.readline())
                            if "error" in result:
                                raise RuntimeError(result)
                            if "return" in result:
                                return result["return"]

                    execute("qmp_capabilities")
                    captures = []
                    for phase in (1, 2):
                        if phase == 2:
                            proc.stdin.write(b"n")
                            proc.stdin.flush()
                            until(b"GFX: phase=2 rect=")
                        path = str(Path(work) / f"phase{phase}.ppm")
                        # QMP actualiza display antes de screendump. Reintento
                        # acotado ante una actualización asíncrona de frontend.
                        reference = expected(phase)
                        for _ in range(10):
                            execute("screendump", {"filename": path})
                            data = ppm(path)
                            if data == reference:
                                break
                            time.sleep(0.1)
                        else:
                            index = next(i for i, (a,b) in enumerate(zip(data,reference)) if a != b)//3
                            raise RuntimeError(f"fase {phase}, primer píxel distinto {(index%WIDTH,index//WIDTH)}: {data[3*index:3*index+3].hex()} != {reference[3*index:3*index+3].hex()}")
                        captures.append(data)
                        print(f"GFX SCREEN {phase}: {WIDTH}x{HEIGHT}, sha256={hashlib.sha256(data).hexdigest()}")
                    changed = sum(captures[0][i:i+3] != captures[1][i:i+3] for i in range(0,len(captures[0]),3))
                    assert changed == 3200, changed
                    # PNG directamente de screendump real, registro pequeño y reproducible.
                    if memory == "32":
                        print("GFX_PNG_BASE64: " + base64.b64encode(png(captures[1])).decode("ascii"))
            proc.stdin.write(b"q")
            proc.stdin.flush()
            until(b"NANO_GFX_TIMER_OK")
            start = re.search(rb"GFX: device=0x[0-9a-f]+ width=320 height=240 pages=(\d+) queue_pages=(\d+) free=(\d+)", output)
            end = re.search(rb"GFX: restored=(\d+) commands=(\d+)", output)
            assert start and end and tuple(map(int,start.groups()[:2])) == (75,1)
            assert int(start[3])+76 == int(end[1]) and int(end[2]) == 11
            assert b"GFX: phase=1 rect=0,0,320,240 bytes=307200 commands=6" in output
            assert b"GFX: phase=2 rect=216,120,80,40 bytes=12800 commands=8" in output
            print(f"GFX OK: {memory} MiB, 2 capturas exactas, 3200 pixeles cambiados, 76 paginas recuperadas")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            print(output.decode("ascii",errors="replace"))


if __name__ == "__main__":
    smoke(sys.argv[1],sys.argv[2])
