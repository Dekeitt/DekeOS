"""QEMU real: dos espacios privados, IPC bloqueante, compartida RO y retirada."""
import os
import re
import select
import subprocess
import sys
import time


def smoke(image, memory, release=True):
    command = [
        "qemu-system-aarch64", "-machine",
        "virt-8.2,virtualization=off,secure=off,gic-version=2", "-cpu", "cortex-a53",
        "-smp", "1", "-m", f"{memory}M", "-nic", "none", "-display", "none",
        "-monitor", "none", "-serial", "stdio", "-no-reboot", "-kernel", image,
    ]
    process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, bufsize=0)
    transcript = bytearray()
    try:
        until = time.monotonic() + 20
        while b"NANO_IPC_TIMER_OK" not in transcript:
            if time.monotonic() >= until or len(transcript) > 65536:
                raise RuntimeError("IPC timeout")
            if select.select([process.stdout], [], [], 0.1)[0]:
                data = os.read(process.stdout.fileno(), 4096)
                if not data:
                    raise RuntimeError("QEMU ended")
                transcript.extend(data)
                if b"BOOT ERROR" in transcript or b"FATAL EXCEPTION" in transcript:
                    raise RuntimeError("kernel error")
        validate(transcript, release)
        print(f"IPC OK: {memory} MiB, dos sesiones, 4 procesos, 2 revocaciones, sin fugas")
    finally:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        print(transcript.decode("ascii", errors="replace"))


def validate(transcript, release=True):
    starts = re.findall(rb"IPC: session mode=(\d+) frames=(\d+) free=(\d+) mailbox=(\d+) context=(\d+)", transcript)
    ends = re.findall(rb"IPC: restored=(\d+) switches=(\d+) blocked=(\d+) preemptions=(\d+) revoked=(\d+)", transcript)
    fast = re.findall(rb"IPC: direct=(\d+) relayed=(\d+)", transcript)
    reaps = re.findall(rb"IPC: reap id=(\d+) frames=(\d+) closed=(\d+) dropped=(\d+) free=(\d+) (?:exit=(\d+)|esr=(0x[0-9a-f]+) far=(0x[0-9a-f]+))", transcript)
    assert len(starts) == len(ends) == 2 and len(reaps) == 4, (starts, ends, reaps)
    for i, (start, end) in enumerate(zip(starts, ends)):
        mode, total, free, boxes, context = map(int, start)
        restored, switches, blocked, preemptions, revoked = map(int, end)
        assert mode == i and total + free == restored and boxes > 0 and context > 0
        assert switches >= 5 and blocked >= 1 and preemptions >= 2 and revoked == 1
        b, a = reaps[2*i:2*i+2]
        assert int(b[0]) == 2 and int(a[0]) == 1, (a, b)
        assert int(b[1])+int(a[1])+1 == total
        assert int(b[2]) == int(a[2]) == 1 and int(b[3]) == int(a[3]) == 0
        assert int(a[4]) == restored and int(b[4]) == free + int(b[1])+1
        assert a[5] == b"21"
        if i == 0:
            assert b[5] == b"22"
        else:
            assert b[7] == b"0xfffffffffe1fc000"
            assert int(b[6],16) & 0x3f == 15
    assert ends[0][0] == ends[1][0]
    # A espera bloqueado "ack", "reply" sale directo hacia B y "done" hacia A.
    assert len(fast) == 2 and all(int(direct) >= 1 for direct, _ in fast), fast
    # Debug audita cada conmutación en el coordinador; Release debe relevar.
    assert all((int(relayed) >= 1) == release for _, relayed in fast), (fast, release)
    assert transcript.count(b"IPC user A: OK") == 2
    assert b"IPC user B: OK" in transcript and b"IPC user B: RO fault expected" in transcript


if __name__ == "__main__":
    smoke(sys.argv[1], sys.argv[2], "--debug" not in sys.argv[3:])
