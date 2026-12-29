"""H24 factorial 2x2: saneado y búsqueda de reservas, sin cambiar carga ni RAM."""
import argparse
import json
import subprocess

from boot_memory_performance import elf, run


VARIANTS = {
    "memset-page": ("memset", "page"),
    "word-page": ("word", "page"),
    "word-bitmap": ("word", "bitmap"),
    "memset-bitmap": ("memset", "bitmap"),
}


def compare(rows):
    reference = rows["memset-page"]
    for variant, row in rows.items():
        assert (row["scrub_backend"], row["range_backend"]) == VARIANTS[variant]
        assert row["recovered"] == 255 and row["root"] == 0x40001000
        assert row["tables"] == reference["tables"] == 7
        assert row["blocks"] == reference["blocks"] and row["pages"] == reference["pages"]
        assert row["range_checks"] == row["blocks"] * (8 if row["range_backend"] == "bitmap" else 512)
        assert row["restored_pages"] - reference["restored_pages"] == reference["kernel_pages"] - row["kernel_pages"]
        assert row["active_pages"] == row["restored_pages"] - 104
        assert row["captures"] == reference["captures"] == 9
        assert row["disk_sha256"] == reference["disk_sha256"]
        assert (row["reads"], row["writes"], row["flushes"]) == (10, 6, 2)
        assert row["frequency"] == reference["frequency"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for variant in VARIANTS:
        parser.add_argument("--"+variant, required=True)
    parser.add_argument("--memory", type=int, nargs="+", required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--repeats", type=int, default=2)
    args = parser.parse_args()
    assert args.repeats > 0
    variants = [(v, getattr(args, v.replace("-", "_"))) for v in VARIANTS]
    variants = [(v, k, elf(k)) for v, k in variants]
    print("BOOT START ENV", args.label, subprocess.check_output(
        ["qemu-system-aarch64", "--version"], text=True).splitlines()[0], flush=True)
    for index, memory in enumerate(args.memory):
        for repeat in range(args.repeats):
            # Rotar el inicio entre configuraciones y revertir la segunda
            # ronda. Cada combinación usa la misma imagen/carga de escritura.
            order = variants[index%len(variants):]+variants[:index%len(variants)]
            if repeat%2:
                order = order[::-1]
            rows = {}
            for variant, kernel, footprint in order:
                row = run(kernel, memory, True, footprint)
                rows[variant] = row
                print("BOOT START BENCH", args.label, memory, repeat,
                      variant, json.dumps(row, separators=(",", ":")), flush=True)
            compare(rows)
    print("BOOT START OK", args.label, flush=True)


if __name__ == "__main__":
    main()
