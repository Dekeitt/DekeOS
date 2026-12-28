"""Consola serie: CPU del host en el prompt y latencia tecla→respuesta (QEMU TCG).

Falla si una consola inactiva vuelve a ocupar la CPU. La latencia se informa
sin umbral: depende del host. No mide energía ni hardware físico.
"""
import argparse
import os
from pathlib import Path
import random
import select
import statistics
import subprocess
import tempfile
import time

from make_fat16 import make
from storage_smoke import command as storage_command


def shell_command(kernel, memory):
    return ["qemu-system-aarch64", "-machine", "virt-8.2,virtualization=off,secure=off,gic-version=2",
            "-cpu", "cortex-a53", "-smp", "1", "-m", f"{memory}M", "-nic", "none", "-display", "none",
            "-monitor", "none", "-serial", "stdio", "-no-reboot", "-kernel", kernel]


def cpu_seconds(pid):
    fields = Path(f"/proc/{pid}/stat").read_text().rsplit(") ", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def measure(command, prompt, key, reply, seconds, keys):
    proc = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0)

    def until(token):
        data, deadline = b"", time.monotonic() + 20
        while token not in data:
            if time.monotonic() > deadline:
                raise RuntimeError(f"sin {token!r}: {data[-200:]!r}")
            if select.select([proc.stdout], [], [], 0.1)[0]:
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    raise RuntimeError("QEMU terminó")
                data += chunk
    try:
        until(prompt)
        time.sleep(0.2)
        cpu, start = cpu_seconds(proc.pid), time.monotonic()
        time.sleep(seconds)
        load = (cpu_seconds(proc.pid) - cpu) / (time.monotonic() - start)
        rng, latency = random.Random(25), []
        for _ in range(keys):
            time.sleep(0.03 + rng.random() * 0.1)  # sin fase fija con el tick de 100 ms
            start = time.monotonic()
            proc.stdin.write(key)
            until(reply)
            latency.append((time.monotonic() - start) * 1000)
        return load, latency
    finally:
        proc.terminate()
        proc.wait(timeout=10)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--shell")
    parser.add_argument("--storage")
    parser.add_argument("--memory", type=int, default=32)
    parser.add_argument("--seconds", type=float, default=2)
    parser.add_argument("--keys", type=int, default=20)
    parser.add_argument("--max-load", type=float, default=0.25, help="fracción de un núcleo; 1 desactiva el límite")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nanoos-console-") as work:
        cases = []
        if args.shell:
            cases.append(("shell", shell_command(args.shell, args.memory), b"nano> ", b"x", b"x"))
        if args.storage:
            image = Path(work) / "disk.img"
            make(image)
            cases.append(("storage", storage_command(args.storage, args.memory, image), b"disk> ", b"\n", b"disk> "))  # sin eco por tecla
        if not cases:
            parser.error("indicar --shell o --storage")
        for name, command, prompt, key, reply in cases:
            load, latency = measure(command, prompt, key, reply, args.seconds, args.keys)
            print(f"CONSOLE: profile={name} idle_cpu={100 * load:.1f}% reply_ms median={statistics.median(latency):.2f} max={max(latency):.2f} n={len(latency)}")
            if args.max_load < 1 and load > args.max_load:
                raise SystemExit(f"{name}: la consola inactiva ocupa {100 * load:.0f}% de un núcleo")


if __name__ == "__main__":
    main()
