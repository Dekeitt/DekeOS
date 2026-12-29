"""Rutinas del kernel en silicio ARM64 real, sin KVM: ejecuta src/native_bench.zig.

    zig build native-bench
    python3 benchmarks/native_arm64.py zig-out/bin --output nativo.json

Solo mide código que no toca hardware. Ni excepciones, ni MMU, ni dispositivos: eso
sigue exigiendo benchmarks/kvm_profile.py en una máquina con /dev/kvm.
"""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import statistics
import subprocess

VARIANTS = ("rt", "asm") # compiler_rt y mem.S
ROUTINES = ("page-clear-4096", "page-check-zero-4096", "copy-64", "copy-512", "copy-4096",
            "fill-strip-asm", "fill-strip-loop", "desktop-strips", "desktop-whole", "editor-two-keys")
LINE = re.compile(r"NATIVE ([a-z0-9-]+) min_ps=(\d+) median_ps=(\d+) rounds=(\d+)")


def parse(text, assembly):
    lines = text.splitlines()
    begin = re.fullmatch(r"NATIVE BEGIN mem_asm=(true|false) hz=(\d+) slots=\d+", lines[0]) if lines else None
    if not begin or begin[1] != ("true" if assembly else "false") or lines[-1] != "NATIVE OK":
        raise ValueError("salida incompleta o de otra variante")
    rows = [LINE.fullmatch(line) for line in lines[1:-1]]
    if not all(rows) or tuple(row[1] for row in rows) != ROUTINES:
        raise ValueError("rutinas inesperadas")
    result = {row[1]: dict(min_ns=int(row[2]) / 1000, median_ns=int(row[3]) / 1000) for row in rows}
    if any(not 0 < row["min_ns"] <= row["median_ns"] for row in result.values()):
        raise ValueError("tiempos imposibles")
    return result


def host():
    if platform.machine() != "aarch64":
        raise RuntimeError("hace falta un Linux AArch64 real; no se emula")
    info = Path("/proc/cpuinfo").read_text()
    cpu = {key: sorted(set(re.findall(rf"^{key}\s*: (.+)$", info, re.M)))
           for key in ("CPU implementer", "CPU part", "CPU variant", "CPU revision")}
    return dict(machine="aarch64", cpu=cpu, count=os.cpu_count(), linux=platform.release(),
                kvm=os.access("/dev/kvm", os.R_OK | os.W_OK))


def summarize(rounds):
    """Mediana entre procesos de la mediana de cada proceso, y su dispersión."""
    result = {}
    for variant in VARIANTS:
        for routine in ROUTINES:
            values = [r[variant][routine]["median_ns"] for r in rounds]
            result[f"{variant}/{routine}"] = dict(median_ns=statistics.median(values), low_ns=min(values), high_ns=max(values))
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("directory", type=Path)
    p.add_argument("--rounds", type=int, default=7)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    machine = host()
    rounds = []
    for i in range(a.rounds):
        order = VARIANTS if i % 2 == 0 else VARIANTS[::-1]
        rounds.append({v: parse(subprocess.run([a.directory / f"nano-native-{v}"], capture_output=True, text=True,
                                               check=True, timeout=120).stdout, v == "asm") for v in order})
    summary = summarize(rounds)
    a.output.write_text(json.dumps(dict(host=machine, rounds=rounds, summary=summary), indent=2) + "\n")
    print("CPU:", json.dumps(machine), "\n")
    print("| Rutina | compiler_rt (ns) | mem.S (ns) | Veces |\n|---|---:|---:|---:|")
    for routine in ROUTINES:
        old, new = (summary[f"{v}/{routine}"]["median_ns"] for v in VARIANTS)
        spread = summary[f"asm/{routine}"]
        print(f"| {routine} | {old:,.1f} | {new:,.1f} ({spread['low_ns']:,.1f}–{spread['high_ns']:,.1f}) | {old / new:.2f} |")


if __name__ == "__main__":
    main()
