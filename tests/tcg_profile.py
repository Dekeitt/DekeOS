"""Perfil de instrucciones de invitado (QEMU TCG) del escritorio persistente.

Cuenta instrucciones, no tiempo: sirve para comparar dos kernels sin ruido del
host, no para estimar ciclos, latencia ni energía de hardware. Requiere cc y nm.

    zig build persistent-image -Dsymbols=true --prefix /tmp/sym
    python3 tests/tcg_profile.py /tmp/sym/bin/nano-persistent.elf
"""
import argparse
import bisect
import collections
import contextlib
import io
import os
import select
from pathlib import Path
import subprocess
import tempfile
import time

import persistent_smoke
from make_fat16 import make

USER = range(0xFFFF_FFFF_FE00_0000, 0xFFFF_FFFF_FE20_0000)
KERNEL = 0x4010_0000


def attribute(rows, symbols):
    """Suma instrucciones por símbolo; symbols = [(dirección, nombre)] ordenado."""
    addresses = [a for a, _ in symbols]
    total = collections.Counter()
    for pc, count in rows:
        index = bisect.bisect_right(addresses, pc) - 1
        if pc in USER:
            name = "EL0"
        elif pc < KERNEL:
            name = "firmware"
        else:
            name = symbols[index][1] if index >= 0 else "kernel (sin símbolos)"
        total[name] += count
    return total


def read_symbols(kernel):
    output = subprocess.run(["aarch64-linux-gnu-nm", "-n", kernel], text=True, capture_output=True, check=True).stdout
    fields = (line.split(maxsplit=2) for line in output.splitlines())
    return [(int(f[0], 16), f[2]) for f in fields if len(f) == 3 and f[1] in "tT" and not f[2].startswith("$")]


def run(kernel, mode, work, memory):
    image, out, plugin = work / f"{mode}.img", work / f"{mode}.txt", work / "profile.so"
    make(image)
    extra = ["-plugin", str(plugin)]
    original = persistent_smoke.command
    os.environ["NANO_PROFILE_OUT"] = str(out)
    try:
        persistent_smoke.command = lambda *a, **k: original(*a, **k) + extra
        if mode == "session":
            with contextlib.redirect_stdout(io.StringIO()):
                persistent_smoke.session(kernel, memory, image, "write")
        else:
            proc = subprocess.Popen(persistent_smoke.command(kernel, memory, image),
                                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            try:
                data, deadline = b"", time.monotonic() + 30
                while b"APPS: frame=1 rect" not in data:
                    if time.monotonic() >= deadline or len(data) > 65536:
                        raise RuntimeError("sin primer frame")
                    if not select.select([proc.stdout], [], [], 0.1)[0]:
                        continue
                    chunk = os.read(proc.stdout.fileno(), 4096)
                    if not chunk:
                        raise RuntimeError("QEMU terminó antes del primer frame")
                    data += chunk
                    if b"BOOT ERROR" in data or b"FATAL EXCEPTION" in data:
                        raise RuntimeError("error del kernel")
                time.sleep(0.2)
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
    finally:
        persistent_smoke.command = original
        os.environ.pop("NANO_PROFILE_OUT", None)
    return [(int(pc, 16), int(n)) for pc, n in (line.split() for line in out.read_text().splitlines())]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("kernel")
    parser.add_argument("--memory", type=int, default=32)
    parser.add_argument("--top", type=int, default=15)
    args = parser.parse_args()
    symbols = read_symbols(args.kernel)
    with tempfile.TemporaryDirectory(prefix="nanoos-profile-") as directory:
        work = Path(directory)
        subprocess.run([os.environ.get("CC", "cc"), "-shared", "-fPIC", "-O2", "-Wl,--unresolved-symbols=ignore-all",
                        "-o", str(work / "profile.so"), str(Path(__file__).with_name("tcg_profile.c"))], check=True)
        for mode in ("boot", "session"):
            counts = attribute(run(args.kernel, mode, work, args.memory), symbols)
            total = sum(counts.values())
            print(f"PROFILE: mode={mode} memory={args.memory} instructions={total}")
            for name, count in counts.most_common(args.top):
                print(f"  {count:>12} {100 * count / total:5.1f}% {name}")


if __name__ == "__main__":
    main()
