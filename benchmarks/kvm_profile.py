"""Perfil de ciclos reales del invitado en una CPU ARM64 física (KVM + perf).

El perfil TCG cuenta instrucciones; aquí perf muestrea ciclos solo mientras se
ejecuta el invitado (eventos :G) y los atribuye a funciones del kernel, y otra
pasada cuenta fallos de TLB, recorridos de tablas y fallos de caché. Exige
ARM64, /dev/kvm y perf: sin ellos termina con error, nunca recurre a TCG.

    zig build persistent-image -Dsymbols=true --prefix /tmp/sym
    NANOBENCH_HARDWARE_ID=mi-placa python3 benchmarks/kvm_profile.py \\
        /tmp/sym/bin/nano-persistent.elf --output perfil.json
"""
import argparse
import collections
import contextlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tests"))
import persistent_smoke
from hardware_arm64 import host_identity, kvm_command
from make_fat16 import make
from tcg_profile import attribute, read_symbols

# Números de evento de PMUv3 (Arm ARM, D13): no dependen de los alias de perf.
EVENTS = {
    "cycles": "cycles:G", "instructions": "instructions:G",
    "l1i_tlb_refill": "r02:G", "l1d_tlb_refill": "r05:G",
    "itlb_walk": "r35:G", "dtlb_walk": "r34:G",
    "l1i_cache_refill": "r01:G", "l1d_cache_refill": "r03:G",
    "branch_mispredict": "r10:G", "exceptions_taken": "r09:G",
}


def guest_command(cmd):
    """QEMU con la CPU física y el acelerador explícito, para que no haya TCG."""
    cmd = kvm_command(cmd)
    return [cmd[0], "-accel", "kvm", *cmd[1:]]


def parse_samples(text):
    """`perf script -F ip`: una dirección hexadecimal por muestra."""
    rows = collections.Counter()
    for line in text.splitlines():
        if line.strip():
            rows[int(line.split()[0], 16)] += 1
    if not rows:
        raise ValueError("perf no registró ninguna muestra del invitado")
    return sorted(rows.items())


def parse_counters(text):
    """`perf stat -x,`. Un evento que la CPU no implementa queda como None; uno
    multiplexado, con la fracción de tiempo medida, para no darlo por exacto."""
    names = {event: name for name, event in EVENTS.items()}
    result = {}
    for line in text.splitlines():
        fields = line.split(",")
        if len(fields) < 5 or fields[2] not in names:
            continue
        measured = fields[0].isdigit()
        result[names[fields[2]]] = dict(value=int(fields[0]) if measured else None,
                                        running_percent=float(fields[4]) if measured else 0.0)
    missing = EVENTS.keys() - result.keys()
    if missing:
        raise ValueError("faltan contadores: " + ", ".join(sorted(missing)))
    if not result["cycles"]["value"]:
        raise ValueError("sin ciclos de invitado: ¿perf_event_paranoid o PMU no disponible?")
    return result


def session(kernel, memory, image, prefix):
    """La misma sesión validada que persistent-smoke, bajo perf."""
    make(image)
    original = persistent_smoke.command
    persistent_smoke.command = lambda *a, **k: [*prefix, *guest_command(original(*a, **k))]
    try:
        with contextlib.redirect_stdout(io.StringIO()):
            persistent_smoke.session(kernel, memory, image, "write")
    finally:
        persistent_smoke.command = original


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("kernel")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--frequency", type=int, default=10000)
    parser.add_argument("--memory", type=int, default=32)
    parser.add_argument("--top", type=int, default=25)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("--rounds debe ser positivo")
    host = host_identity()
    if shutil.which("perf") is None:
        raise RuntimeError("perf es obligatorio")
    symbols = read_symbols(args.kernel)
    if not symbols:
        raise ValueError("kernel sin símbolos: compilar con -Dsymbols=true")
    samples = collections.Counter()
    counters = []
    with tempfile.TemporaryDirectory(prefix="nanoos-kvm-") as directory:
        work = Path(directory)
        for index in range(args.rounds):
            data, stat = work / f"{index}.data", work / f"{index}.csv"
            session(args.kernel, args.memory, work / "disk.img",
                    ["perf", "record", "-q", "-e", "cycles:G", "-F", str(args.frequency), "-o", str(data), "--"])
            script = subprocess.run(["perf", "script", "-i", str(data), "-F", "ip"],
                                    text=True, capture_output=True, check=True).stdout
            samples.update(dict(parse_samples(script)))
            session(args.kernel, args.memory, work / "disk.img",
                    ["perf", "stat", "-x,", "-e", ",".join(EVENTS.values()), "-o", str(stat), "--"])
            counters.append(parse_counters(stat.read_text()))
    functions = attribute(sorted(samples.items()), symbols)
    total = sum(functions.values())
    report = dict(schema=1, system="NanoOS-ARM64-KVM-profile-v1", platform=host, rounds=args.rounds,
                  samples=total, functions=dict(functions.most_common()), counters=counters,
                  limitations="Muestreo estadístico de ciclos de invitado; dispositivos y GIC virtuales, y cada "
                              "MMIO sale al host. No es el arranque nativo de una placa.")
    args.output.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print(f"KVM PROFILE: rounds={args.rounds} samples={total}")
    for name, count in functions.most_common(args.top):
        print(f"  {count:>8} {100 * count / total:5.1f}% {name}")
    for name in EVENTS:
        values = sorted(c[name]["value"] for c in counters if c[name]["value"] is not None)
        print(f"  {name}: " + (str(values[len(values) // 2]) if values else "no disponible en esta CPU"))


if __name__ == "__main__":
    main()
