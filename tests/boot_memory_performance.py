"""A/B memoria de arranque: mismo escritorio, disco y carga; métricas de RAM y tiempo."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import tempfile

from boot_smoke import validate_boot_memory
from check_elf import check
from make_fat16 import make, NOTE_LBA
from persistent_smoke import NEW_NOTE, session


def elf(kernel):
    raw = Path(kernel).read_bytes()
    check(raw)
    phoff = struct.unpack_from("<Q", raw, 32)[0]
    phentsize, phnum = struct.unpack_from("<HH", raw, 54)
    loads = [struct.unpack_from("<IIQQQQQQ", raw, phoff + i * phentsize)
             for i in range(phnum)]
    return dict(elf_bytes=len(raw), load_bytes=sum(p[6] for p in loads if p[0] == 1))


def parse(serial, memory, reclaim):
    result = validate_boot_memory(serial, memory, False, mmio_count=7,
                                  expected_reclaim=int(reclaim))
    del result["frame"]
    scrub_backend = re.search(rb"BOOTMEM: scrub_backend=(memset|word)\r?\n", serial)
    range_backend = re.search(rb"BOOTMEM: range_backend=(page|bitmap) checks=(\d+)\r?\n", serial)
    scrub = re.search(rb"BOOTMEM: scrub_ticks=(\d+)\r?\n", serial)
    mapping = re.search(rb"BOOTMEM: map_ticks=(\d+) freq=(\d+)\r?\n", serial)
    active = re.search(rb"APPS: contexts=4 private_pages=25 mailbox=\d+ free=(\d+)", serial)
    initial = re.search(rb"PERSIST: initial=(\d+) ro=0", serial)
    restored = re.search(rb"PERSIST: restored=(\d+) reads=(\d+) writes=(\d+) flushes=(\d+)", serial)
    assert scrub_backend and range_backend and scrub and mapping and active and initial and restored
    backend = range_backend[1].decode()
    checks = int(range_backend[2])
    assert checks == result["blocks"] * (8 if backend == "bitmap" else 512)
    scrub_ticks = int(scrub[1])
    map_ticks, hz = map(int, mapping.groups())
    assert hz > 0 and map_ticks > 0 and (not reclaim or scrub_ticks > 0)
    active = int(active[1])
    assert result["remaining"] == int(initial[1]) == int(restored[1])
    assert result["remaining"] - active == 104
    result.update(scrub_backend=scrub_backend[1].decode(), range_backend=backend, range_checks=checks,
                  scrub_ticks=scrub_ticks, map_ticks=map_ticks, frequency=hz,
                  scrub_ms=scrub_ticks*1000/hz, map_ms=map_ticks*1000/hz,
                  active_pages=active, restored_pages=int(restored[1]),
                  reads=int(restored[2]), writes=int(restored[3]), flushes=int(restored[4]))
    return result


def run(kernel, memory, reclaim, footprint):
    with tempfile.TemporaryDirectory(prefix="nano-boot-memory-") as work:
        image = Path(work)/"disk.img"
        make(image)
        desired = bytearray(image.read_bytes())
        desired[NOTE_LBA*512:NOTE_LBA*512+16] = NEW_NOTE
        observed = session(kernel, memory, image, "write", measure=True)
        assert image.read_bytes() == desired
        result = parse(observed.pop("serial"), memory, reclaim)
        result.update(observed, **footprint, disk_sha256=hashlib.sha256(desired).hexdigest())
        return result


def compare(a, b):
    # Contabilidad exacta: el coste de kernel/mesas puede cambiar. Nunca
    # promocionar 255 páginas brutas como ahorro neto si cambia PT_LOAD.
    assert a["recovered"] == 0 and b["recovered"] == 255
    assert b["free"] - a["free"] == 255 - (b["kernel_pages"] - a["kernel_pages"])
    assert b["restored_pages"] - a["restored_pages"] == (
        b["free"] - a["free"] - (b["tables"] - a["tables"]))
    assert b["restored_pages"] > a["restored_pages"]
    assert b["active_pages"] - a["active_pages"] == b["restored_pages"] - a["restored_pages"]
    assert a["disk_sha256"] == b["disk_sha256"]
    assert all(a[k] == b[k] for k in ("captures", "reads", "writes", "flushes", "blocks", "frequency"))
    assert a["captures"] > 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--keep", required=True)
    parser.add_argument("--reclaim", required=True)
    parser.add_argument("--memory", type=int, nargs="+", required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--repeats", type=int, default=2)
    args = parser.parse_args()
    assert args.repeats > 0
    variants = [(False, args.keep, elf(args.keep)), (True, args.reclaim, elf(args.reclaim))]
    print("BOOT MEMORY ENV", args.label, subprocess.check_output(
        ["qemu-system-aarch64", "--version"], text=True).splitlines()[0], flush=True)
    for index, memory in enumerate(args.memory):
        for repeat in range(args.repeats):
            results = {}
            order = variants if (index+repeat)%2 == 0 else variants[::-1]
            for reclaim, kernel, footprint in order:
                row = run(kernel, memory, reclaim, footprint)
                results[reclaim] = row
                print("BOOT MEMORY BENCH", args.label, memory, repeat,
                      "reclaim" if reclaim else "keep", json.dumps(row, separators=(",", ":")), flush=True)
            compare(results[False], results[True])
    print("BOOT MEMORY OK", args.label, flush=True)


if __name__ == "__main__":
    main()
