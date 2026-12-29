"""Entrada real vía QMP y oráculo de pantalla completa para el compositor EL0."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import select
import socket
import subprocess
import sys
import tempfile
import time
from gfx_smoke import WIDTH, HEIGHT, ppm, png


def expected(phase):
    pixels = bytearray(WIDTH * HEIGHT * 3)
    def fill(x, y, w, h, color):
        left, right = max(0, x), min(WIDTH, x + w)
        if right <= left:
            return
        row = color.to_bytes(3, "big") * (right - left)
        for yy in range(max(0, y), min(HEIGHT, y + h)):
            start = (yy * WIDTH + left) * 3
            pixels[start:start + len(row)] = row

    fill(0, 0, WIDTH, HEIGHT, 0x0b1725)
    fill(0, 0, 320, 24, 0x203248)
    fill(8, 7, 10, 10, 0x41c7b1)
    fill(24, 9, 36, 5, 0xb5c4d2)
    fill(284, 9, 28, 5, 0x91a7ff)
    a = (18, 49) if phase < 4 else (42, 61)
    focus = 0 if phase in (3, 4, 7) else 1
    for identity in (1 - focus, focus):
        if identity == 1 and phase == 7:
            continue
        x, y = a if identity == 0 else (127, 94)
        w, h = (168, 116) if identity == 0 else (170, 116)
        accent = (0x41c7b1, 0x91a7ff)[identity]
        fill(x, y, w, h, 0x445568)
        fill(x+1, y+1, w-2, h-2, 0x152334)
        fill(x+1, y+1, w-2, 19, accent if focus == identity else 0x33465a)
        fill(x+8, y+6, 8, 8, 0x102032)
        fill(x+21, y+8, 35 if identity == 0 else 26, 4, 0x102032)
        fill(x+w-14, y+5, 9, 10, 0x102032)
        fill(x+w-12, y+9, 5, 2, 0xf3f6fa)
        fill(x+12, y+32, w-24, 2, 0x33465a)
        if identity == 0:
            for i, bar in enumerate((46,39,32,25,18)):
                fill(x+18+i*27, y+100-bar, 17, bar, accent)
        else:
            fill(x+12, y+46, 36, 36, 0x41c7b1 if phase >= 6 else 0xbe8d58)
            fill(x+58, y+48, 82, 5, 0x9caec2)
            fill(x+58, y+62, 57, 4, 0x445568)
            fill(x+58, y+75, 70, 4, 0x445568)
    x, y = (8,32) if phase == 1 else (38,58) if phase < 4 else (62,70)
    fill(x, y, 2, 10, 0xf3f6fa)
    fill(x+2, y+2, 2, 6, 0xf3f6fa)
    fill(x+4, y+4, 4, 2, 0xf3f6fa)
    return bytes(pixels)


def move(dx, dy):
    return [{"type": "rel", "data": {"axis": axis, "value": val}}
            for axis, val in (("x", dx), ("y", dy))]


def click(down):
    return [{"type": "btn", "data": {"down": down, "button": "left"}}]


def key(code, down):
    return [{"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": code}}}]


def smoke(image, memory):
    with tempfile.TemporaryDirectory(prefix="nano-desktop-") as work:
        qmp = str(Path(work) / "qmp.sock")
        cmd = ["qemu-system-aarch64", "-machine",
               "virt-8.2,virtualization=off,secure=off,gic-version=2", "-cpu", "cortex-a53",
               "-smp", "1", "-m", f"{memory}M", "-nic", "none",
               "-global", "virtio-mmio.force-legacy=false", "-device", "virtio-gpu-device",
               "-device", "virtio-keyboard-device", "-device", "virtio-mouse-device",
               "-display", "none", "-monitor", "none", "-qmp", f"unix:{qmp},server=on,wait=off",
               "-serial", "stdio", "-no-reboot", "-append", "frame-log", "-kernel", image]
        proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, bufsize=0)
        output = bytearray()

        def until(pattern):
            deadline = time.monotonic() + 20
            while True:
                match = re.search(pattern, output)
                if match:
                    return match
                if time.monotonic() >= deadline or len(output) > 65536:
                    raise RuntimeError(f"timeout {pattern!r}")
                if select.select([proc.stdout], [], [], 0.1)[0]:
                    data = os.read(proc.stdout.fileno(), 4096)
                    if not data:
                        raise RuntimeError("QEMU ended")
                    output.extend(data)
                    if b"BOOT ERROR" in output or b"FATAL EXCEPTION" in output:
                        raise RuntimeError("kernel error")

        try:
            until(rb"DESK: frame=1 rect=")
            with socket.socket(socket.AF_UNIX) as sock:
                sock.settimeout(8)
                sock.connect(qmp)
                with sock.makefile("rwb") as stream:
                    assert "QMP" in json.loads(stream.readline())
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

                    def send(events):
                        execute("input-send-event", {"events": events})

                    execute("qmp_capabilities")
                    captures = []
                    for phase in range(1, 8):
                        if phase == 2:
                            send(move(30, 26))
                        elif phase == 3:
                            send(click(True))
                        elif phase == 4:
                            send(move(24, 12))
                        elif phase == 5:
                            send(click(False))
                            send(key("tab", True))
                        elif phase == 6:
                            send(key("tab", False))
                            send(key("ret", True))
                        elif phase == 7:
                            send(key("ret", False))
                            send(key("q", True))
                        match = until(rb"DESK: frame=" + str(phase).encode() +
                                      rb" rect=(\d+),(\d+),(\d+),(\d+) bytes=(\d+)\r?\n")
                        x,y,w,h,transferred = map(int, match.groups())
                        assert 0 <= x < WIDTH and 0 <= y < HEIGHT and 0 < w <= WIDTH-x and 0 < h <= HEIGHT-y
                        assert transferred == 4*w*h
                        if phase == 1:
                            assert (x,y,w,h) == (0,0,320,240)
                        else:
                            assert transferred < 307200
                        reference = expected(phase)
                        path = str(Path(work) / f"frame{phase}.ppm")
                        for _ in range(10):
                            execute("screendump", {"filename": path})
                            data = ppm(path)
                            if data == reference:
                                break
                            time.sleep(0.1)
                        else:
                            index = next(i for i,(a,b) in enumerate(zip(data,reference)) if a != b)//3
                            raise RuntimeError(f"frame {phase}: primer píxel distinto {(index%WIDTH,index//WIDTH)}")
                        if captures:
                            changed = 0
                            for i in range(WIDTH*HEIGHT):
                                if captures[-1][3*i:3*i+3] != data[3*i:3*i+3]:
                                    assert x <= i%WIDTH < x+w and y <= i//WIDTH < y+h
                                    changed += 1
                            assert changed > 0
                        captures.append(data)
                        print(f"DESK SCREEN {phase}: {WIDTH}x{HEIGHT}, bytes={transferred}, sha256={hashlib.sha256(data).hexdigest()}")
                    if memory == "32":
                        print("DESK_PNG_BASE64: " + base64.b64encode(png(captures[5])).decode("ascii"))
                    send(key("q", False))
                    send(key("esc", True))
                    until(rb"NANO_DESKTOP_TIMER_OK")
            start = re.search(rb"DESK: isolated EL0 pages=(\d+) dma_pages=78 initial=(\d+) free=(\d+)", output)
            end = re.search(rb"DESK: restored=(\d+) rejected=6 frames=7", output)
            assert start and end and int(start[2]) == int(end[1])
            assert int(start[1]) + 78 + int(start[3]) == int(start[2])
            print(f"DESKTOP OK: {memory} MiB, 7 capturas exactas, 6 lotes rechazados, {78+int(start[1])} páginas recuperadas")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            print(output.decode("ascii", errors="replace"))


if __name__ == "__main__":
    smoke(sys.argv[1], sys.argv[2])
