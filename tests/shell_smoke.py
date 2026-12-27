"""Prueba bidireccional del perfil interactivo. QEMU real, sin terminal humano."""
import os
import re
import select
import subprocess
import sys
import time


def smoke(image, memory):
    command = [
        "qemu-system-aarch64", "-machine",
        "virt-8.2,virtualization=off,secure=off,gic-version=2", "-cpu", "cortex-a53",
        "-smp", "1", "-m", f"{memory}M", "-nic", "none", "-display", "none",
        "-monitor", "none", "-serial", "stdio", "-no-reboot", "-kernel", image,
    ]
    process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, bufsize=0)
    transcript = bytearray()
    position = 0

    def until(token):
        nonlocal position
        deadline = time.monotonic() + 20
        while True:
            end = transcript.find(token, position)
            if end >= 0:
                result = bytes(transcript[position:end + len(token)])
                position = end + len(token)
                return result
            if len(transcript) > 65536 or time.monotonic() >= deadline:
                raise RuntimeError(f"no llegó {token!r}")
            if select.select([process.stdout], [], [], 0.1)[0]:
                data = os.read(process.stdout.fileno(), 4096)
                if not data:
                    raise RuntimeError("QEMU terminó antes del marcador")
                transcript.extend(data)
                if b"BOOT ERROR" in transcript or b"FATAL" in transcript:
                    raise RuntimeError("fallo de kernel")

    def send(data):
        # No desbordar FIFO ante un host lento: líneas cortas y ritmo de terminal.
        for byte in data:
            process.stdin.write(bytes([byte]))
            process.stdin.flush()
            time.sleep(0.012)

    def request(data, expected):
        send(data)
        reply = until(b"nano> ")
        if expected not in reply:
            raise RuntimeError(f"respuesta a {data!r}: {reply!r}, falta {expected!r}")
        return reply

    try:
        until(b"nano> ")
        request(b"help\r\n", b"help | ls | cat /file | sysinfo | run demo | exit")
        request(b"lsx\x7f\n", b"/welcome.txt\r\n")
        request(b"cat /welcome.txt\n", b"NanoOS RAM disk\r\n")
        request(b"cat /absent\n", b"error: open")
        request(b"help extra\n", b"error: arguments")
        request(b"wat\n", b"error: unknown command")
        request(b"x" * 97 + b"\n", b"error: line too long")
        reply = request(b"sysinfo\n", b"ABI=1 ticks=")
        assert re.search(rb"ABI=1 ticks=[1-9][0-9]* max_io=256", reply), reply
        request(b"run absent\n", b"error: program")
        for _ in range(2):
            reply = request(b"run demo\n", b"DEMO: hola desde EL0")
            assert b"SHELL: demo exit=7" in reply, reply
            request(b"cat /welcome.txt\n", b"NanoOS RAM disk")
        send(b"exit\n")
        until(b"SHELL: halted status=0")
        starts = re.findall(rb"SHELL: start (shell|demo) frames=(\d+) free=(\d+)", transcript)
        reaps = re.findall(rb"SHELL: reap (shell|demo) closed=(\d+) remaining=0 restored=(\d+) unmapped=(\d+) irq=(\d+)", transcript)
        assert [x[0] for x in starts] == [b"shell", b"demo", b"shell", b"demo", b"shell"], starts
        assert [x[0] for x in reaps] == [x[0] for x in starts], reaps
        initial = int(reaps[0][2])
        for (role, frames, free), (_, closed, restored, unmapped, _) in zip(starts, reaps):
            assert int(free) + int(frames) == int(restored) == initial
            assert int(unmapped) + 2 == int(frames)
            assert int(closed) == (1 if role == b"demo" else 0)
        assert sum(int(x[4]) for x in reaps) > 0
        print(f"SHELL OK: {memory} MiB, 5 contextos, 2 demos, free={initial}, sin fugas")
    finally:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        print(transcript.decode("ascii", errors="replace"))


if __name__ == "__main__":
    smoke(sys.argv[1], sys.argv[2])
