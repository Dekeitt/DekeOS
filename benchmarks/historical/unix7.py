"""UNIX V7 en SIMH: instrucciones PDP-11 por operación, no tiempo.

El simulador se para en el manejador de nice() del kernel y se lee su reloj, que avanza
una unidad por instrucción. Incluye las interrupciones de reloj; al esperar con WAIT salta
al siguiente evento, así que las operaciones que duermen quedan como cota superior."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import statistics
import tempfile
import time

try:
    import pexpect
except ImportError:
    pexpect = None

HERE = Path(__file__).resolve().parent
NAMES = (("nice", 1), ("cpu", 1000000), ("memory", 65024), ("getpid", 1000), ("open-close", 64),
         ("file-write-512", 1), ("file-read-512", 1), ("fork-wait", 1), ("exec-wait", 1),
         ("ipc-8", 32), ("ipc-64", 32))
ROUNDS = 6


def summarize(times):
    """times: lecturas del reloj, dos por medida. Resta el coste de la propia marca."""
    if len(times) != 2 * len(NAMES) * ROUNDS:
        raise ValueError(f"se esperaban {2 * len(NAMES) * ROUNDS} marcas y hay {len(times)}")
    if any(b <= a for a, b in zip(times, times[1:])):
        raise ValueError("el reloj del simulador no avanza")
    spans = [b - a for a, b in zip(times[::2], times[1::2])]
    rows = [spans[i:i + len(NAMES)] for i in range(0, len(spans), len(NAMES))]
    mark = min(row[0] for row in rows)
    metrics = {}
    for column, (name, operations) in enumerate(NAMES):
        if name == "nice":
            continue
        raw = [row[column] - mark for row in rows]
        if min(raw) <= 0:
            raise ValueError("medida por debajo del coste de la marca: " + name)
        # La primera ronda llena la caché de bloques del sistema.
        metrics[name] = {"unit": "pdp11-instructions/operation", "operations": operations,
                         "median": statistics.median(raw[1:]) / operations, "raw": raw}
    return mark, metrics


def measure(disk, log, ram):
    with tempfile.TemporaryDirectory() as tmp:
        shutil.copy(disk, Path(tmp) / "v7.dsk")
        (Path(tmp) / "boot.ini").write_text(
            f"set cpu u18\nset cpu {ram}k\nset rl0 rl02\nattach rl0 v7.dsk\nboot rl0\n")
        job = pexpect.spawn("pdp11", ["boot.ini"], cwd=tmp, encoding="latin1", timeout=30, echo=False)
        job.logfile_read = log
        job.delaybeforesend = 0

        def simulator(command, expected=r"sim> "):
            job.send(command + "\r")
            job.expect(expected)
            return job.before

        def typed(line):
            # El terminal de 1979 pierde caracteres si llegan seguidos: se espera cada eco.
            for char in line:
                job.send(char)
                job.expect_exact(char)
            job.send("\r")
            job.expect_exact("\n")

        try:
            job.expect_exact("@")
            job.send("boot\r")
            job.expect(r"New Boot[^:]*: ")
            typed("rl(0,0)rl2unix")
            job.expect(r"mem = ([0-9]+)")
            free = int(job.match[1])
            job.expect("# ")
            typed("nm /rl2unix | grep _nice")
            job.expect(r"([0-7]{6}) T _nice")
            address = job.match[1]
            job.expect("# ")
            typed("size /rl2unix")
            job.expect(r"= ([0-9]+)b")
            kernel = int(job.match[1])
            job.expect("# ")
            typed("mkdir /tmp; cat >nb.c")
            for line in (HERE / "unix7.c").read_text().splitlines():
                if line.lstrip().startswith(("/*", "*")):
                    continue
                typed(re.sub(r"\s*/\*.*?\*/", "", line).replace("\t", " "))
            job.send("\x04")
            job.expect("# ")
            typed("cc -O nb.c -o nb && echo compiled")
            job.expect("compiled")
            job.expect("# ")
            job.send("\x05")
            job.expect("sim> ")
            simulator("break " + address)
            job.send("cont\r")
            # El simulador lee por líneas: lo que llegue pegado a «cont» se lo queda él.
            time.sleep(0.5)
            typed("./nb")
            times = []
            for _ in range(2 * len(NAMES) * ROUNDS):
                if job.expect([r"Breakpoint, PC: " + address, "V7 FAIL"], timeout=60):
                    raise ValueError("el programa de UNIX V7 detectó un error")
                job.expect("sim> ")
                times.append(float(re.search(r"Time:\s+([0-9.]+)", simulator("show time"))[1]))
                job.send("cont\r")
            job.expect("V7 DONE")
        finally:
            job.close(force=True)
    mark, metrics = summarize(times)
    return {"kernel_bytes_in_memory": kernel, "free_memory_bytes": free, "mark_instructions": mark,
            "metrics": metrics}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--disk", type=Path, required=True, help="unix_v7_rl.dsk de uv7swre.zip")
    parser.add_argument("--ram-kib", type=int, default=256)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if pexpect is None:
        parser.error("hace falta python3-pexpect")
    report = {"schema": "NanoBench-unix-v7-v1", "system": "UNIX V7", "status": "failed",
              "simulator": "SIMH pdp11, cpu u18", "ram_kib": args.ram_kib,
              "disk_sha256": hashlib.sha256(args.disk.read_bytes()).hexdigest()}
    try:
        with args.output.with_suffix(".log").open("w") as log:
            report.update(measure(args.disk, log, args.ram_kib), status="measured")
    finally:
        args.output.write_text(json.dumps(report, indent=2) + "\n")
    for name, metric in report["metrics"].items():
        print(f"{name:16}{metric['median']:12.1f}")


if __name__ == "__main__":
    main()
