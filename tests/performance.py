"""Microbenchmarks reproducibles en QEMU TCG, sin usar ningún disco físico."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import select
import statistics
import subprocess
import tempfile
import time

from make_fat16 import make
from storage_smoke import command

SAMPLE = re.compile(rb"BENCH sample=(\d+) cache=(\d+) mount_ticks=(\d+) mount_io=(\d+) read_ticks=(\d+) read_io=(\d+)")
META = re.compile(rb"BENCH freq=(\d+) mounts=(\d+) reads=(\d+)")


def capture(args, marker, timeout=30, *, accel="tcg"):
    if accel not in ("tcg","kvm"): raise ValueError("unsupported accelerator")
    begin = time.monotonic_ns()
    proc = subprocess.Popen([args[0], "-accel", accel, *args[1:]], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, bufsize=0)
    data = bytearray()
    try:
        until = time.monotonic() + timeout
        while marker not in data:
            if time.monotonic() > until or len(data) > 65536:
                raise RuntimeError(f"timeout/overflow: {data.decode(errors='replace')}")
            if select.select([proc.stdout], [], [], 0.1)[0]:
                new = os.read(proc.stdout.fileno(), 4096)
                if not new:
                    raise RuntimeError(f"QEMU exited: {data.decode(errors='replace')}")
                data.extend(new)
                if b"BOOT ERROR" in data or b"FATAL EXCEPTION" in data:
                    raise RuntimeError(data.decode(errors="replace"))
        return bytes(data), (time.monotonic_ns()-begin)/1e6
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def metrics(data):
    meta = META.search(data)
    if not meta:
        raise ValueError("metadata missing")
    frequency, mounts, reads = map(int, meta.groups())
    assert frequency > 0 and mounts == 32 and reads == 128
    samples = {}
    for match in SAMPLE.finditer(data):
        index, cached, mt, mi, rt, ri = map(int, match.groups())
        assert index in range(9) and cached in (0,1) and (index,cached) not in samples
        assert mt > 0 and rt > 0
        assert mi == mounts*(4 if cached else 14)
        assert ri == reads*(2 if cached else 6)
        samples[index,cached] = (mt*1e6/frequency/mounts, rt*1e6/frequency/reads)
    assert len(samples)==18
    result = {"frequency_hz": frequency, "samples": 9, "mounts_per_sample": mounts, "reads_per_sample": reads}
    for cached, label in ((0,"uncached"),(1,"cached")):
        m, r = zip(*(samples[i,cached] for i in range(9)))
        result[label] = {"mount_us": summary(m), "read_700b_us": summary(r),
                         "mount_sectors": 4 if cached else 14, "read_sectors": 2 if cached else 6}
    return result


def summary(values):
    return {"median": round(statistics.median(values),3), "min": round(min(values),3),
            "max": round(max(values),3), "samples": [round(x,3) for x in values]}


def normal_command(kernel, memory):
    return ["qemu-system-aarch64","-machine","virt-8.2,virtualization=off,secure=off,gic-version=2",
            "-cpu","cortex-a53","-smp","1","-m",f"{memory}M","-nic","none",
            "-display","none","-monitor","none","-serial","stdio","-no-reboot","-kernel",kernel]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--minimum", required=True)
    parser.add_argument("--storage", required=True)
    parser.add_argument("--small", required=True)
    parser.add_argument("--fast", required=True)
    args = parser.parse_args()
    version = subprocess.check_output(["qemu-system-aarch64","--version"], text=True).splitlines()[0]
    print("PERF ENV:", platform.machine(), platform.processor(), version, flush=True)
    with tempfile.TemporaryDirectory(prefix="nano-bench-") as directory:
        image=Path(directory)/"perf.img"
        make(image)
        original=hashlib.sha256(image.read_bytes()).hexdigest()
        # Arranque host -> marcador serie. No mide tiempo puro del kernel.
        for memory in (32,64):
            samples = [[],[]]
            for i in range(10):
                for profile in (0,1) if i%2==0 else (1,0):
                    if profile==0:
                        _,elapsed=capture(normal_command(args.minimum,memory),b"NANO_IDLE_READY")
                    else:
                        _,elapsed=capture(command(args.storage,memory,image,True),b"disk> ")
                    if i: samples[profile].append(elapsed)  # primer arranque excluido
            for profile,label in enumerate(("minimum","storage")):
                print("PERF BOOT",memory,label,json.dumps(summary(samples[profile])),flush=True)
        for label,kernel in (("ReleaseSmall",args.small),("ReleaseFast",args.fast)):
            data,_=capture(command(kernel,32,image,True),b"NANO_BENCH_OK",timeout=120)
            print(data.decode(errors="replace"),flush=True)
            print("PERF RESULT",label,json.dumps(metrics(data)),flush=True)
        assert hashlib.sha256(image.read_bytes()).hexdigest()==original
        print("PERF OK: disk unchanged",original,flush=True)


if __name__=="__main__":
    main()
