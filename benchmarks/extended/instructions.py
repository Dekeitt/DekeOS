"""Compara servicios por instrucciones ejecutadas, no por tiempo.

Con `-icount shift=0` QEMU avanza el reloj del invitado 1 ns por instrucción, así que los
ns de posix-v1 y nano-v1 son instrucciones. Los tiempos de TCG no sirven para esto: vacía
su TLB en cada cambio de TTBR y castiga a los sistemas que cambian de tablas al entrar al
kernel. UNIX V7 cuenta instrucciones PDP-11: es otra arquitectura, se muestra aparte."""
import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import kernel_campaign

# servicio: (NanoOS, POSIX, UNIX V7)
ROWS = (
    ("Llamada mínima al sistema", "info-version", "getpid", "getpid"),
    ("Abrir y cerrar un archivo", "open-close", "open-close", "open-close"),
    ("Leer 512 bytes", "file-read-512", "file-read-512", "file-read-512"),
    ("Escribir 512 bytes, sin forzar a disco", "file-write-512", "file-write-512", "file-write-512"),
    ("Mensaje de 8 bytes, ida y vuelta", "ipc-8", "ipc-8", "ipc-8"),
    ("Mensaje de 64 bytes, ida y vuelta", "ipc-64", "ipc-64", "ipc-64"),
    ("Crear un proceso y esperarlo", None, "fork-wait", "fork-wait"),
    ("Crear un proceso, cargar un programa y esperarlo", None, "exec-wait", "exec-wait"),
)
COLUMNS = ("NanoOS", "Linux", "FreeBSD", "UNIX V7")


def counted(report):
    """Medianas de un informe de run_guest.py, solo si contó instrucciones."""
    command = report.get("command", [])
    if report.get("status") != "measured" or "-icount" not in command or \
            not command[command.index("-icount") + 1].startswith("shift=0"):
        raise ValueError("el informe no viene de una ejecución con -icount shift=0")
    return {name: metric["stats"]["median"] for name, metric in report["report"]["metrics"].items()}


def nano_ipc(log):
    samples = kernel_campaign.ipc_samples(log)
    out = {}
    for size, ticks in samples["ticks"].items():
        ordered = sorted(ticks[samples["warmup"]:])
        nanoseconds = ordered[len(ordered) // 2] * 1_000_000_000 / samples["frequency"]
        out["ipc-" + size] = nanoseconds / samples["roundtrips_per_batch"]
    return out


def table(nano, linux, freebsd, v7):
    rows = {}
    for title, ours, posix, old in ROWS:
        rows[title] = dict(zip(COLUMNS, (nano[ours] if ours else None, linux[posix],
                                         freebsd[posix], v7[old]["median"])))
    return rows


def markdown(rows):
    def cell(value):
        return "no existe" if value is None else f"{value:,.0f}".replace(",", ".")
    lines = ["| Instrucciones por operación | " + " | ".join(COLUMNS) + " |",
             "|---|" + "---:|" * len(COLUMNS)]
    lines += [f"| {title} | " + " | ".join(cell(row[c]) for c in COLUMNS) + " |"
              for title, row in rows.items()]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("nano", "nano-ipc-log", "linux", "freebsd", "unix-v7", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    load = lambda path: json.loads(path.read_text())
    v7 = load(args.unix_v7)
    if v7["status"] != "measured":
        raise SystemExit("la medida de UNIX V7 no terminó")
    rows = table({**counted(load(args.nano)), **nano_ipc(args.nano_ipc_log.read_bytes())},
                 counted(load(args.linux)), counted(load(args.freebsd)), v7["metrics"])
    args.output.write_text(json.dumps({
        "schema": "NanoBench-guest-instructions-v1", "unit": "instructions/operation",
        "isa": {"NanoOS": "aarch64", "Linux": "aarch64", "FreeBSD": "aarch64", "UNIX V7": "pdp-11"},
        "rows": rows}, indent=2, ensure_ascii=False) + "\n")
    print(markdown(rows))


if __name__ == "__main__":
    main()
