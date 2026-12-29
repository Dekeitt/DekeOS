"""Repeated, balanced H26 production desktop benchmarks (not instrumented ELF).

Uses the existing persistent pixel oracle and verifies the entire disk after
each boot. Host wall time includes emulator creation; host CPU time is not
physical energy. Every independent boot is retained, no automatic speed gate.
"""
import argparse
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import tempfile

from nanobench import distribution

MODES = ("ReleaseSmall", "ReleaseFast")
MEMORIES = (8, 32)
METRICS = ("first_frame_ms", "first_frame_cpu_ms", "session_ms", "session_cpu_ms")


def schedule(repeats):
    if type(repeats) is not int or repeats < 2 or repeats % 2:
        raise ValueError("use an even number of independent boot pairs >= 2")
    for memory in MEMORIES:
        for index in range(repeats):
            yield memory, index, MODES if index % 2 == 0 else MODES[::-1]


def validate_disk(original, actual, lba, note):
    expected = bytearray(original)
    offset = lba * 512
    expected[offset:offset+len(note)] = note
    if actual != expected:
        raise ValueError("unexpected full-disk change")
    return hashlib.sha256(actual).hexdigest()


def summarize(rounds, repeats):
    expected = list(schedule(repeats))
    if len(rounds) != len(expected):
        raise ValueError("incomplete campaign")
    groups = {}
    ratios = {}
    for row, (memory, index, order) in zip(rounds, expected):
        if (row["memory_mib"], row["pair"], row["order"]) != (memory, index, list(order)):
            raise ValueError("unbalanced campaign")
        if set(row["results"]) != set(MODES):
            raise ValueError("missing profile")
        for mode, result in row["results"].items():
            if result["captures"] != 9:
                raise ValueError("incomplete pixel validation")
            if result["first_frame_ms"] <= 0 or result["session_ms"] < result["first_frame_ms"]:
                raise ValueError("invalid host times")
            if result["session_cpu_ms"] < result["first_frame_cpu_ms"]:
                raise ValueError("invalid CPU times")
            for metric in METRICS:
                groups.setdefault(f"{memory}/{mode}/{metric}", []).append(result[metric])
        for metric in ("first_frame_ms", "session_ms"):
            ratio = row["results"]["ReleaseFast"][metric] / row["results"]["ReleaseSmall"][metric]
            ratios.setdefault(f"{memory}/ReleaseFast_over_ReleaseSmall/{metric}", []).append(ratio)
    return {
        "metrics": {key: distribution(values) for key, values in groups.items()},
        "paired_time_ratios": {key: distribution(values) for key, values in ratios.items()},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--small", type=Path, required=True)
    parser.add_argument("--fast", type=Path, required=True)
    parser.add_argument("--repeats", type=int, default=6)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--logs", type=Path, required=True)
    args = parser.parse_args()
    plan = list(schedule(args.repeats))
    args.logs.mkdir(parents=True, exist_ok=True)
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tests"))
    import persistent_smoke
    from make_fat16 import make, NOTE_LBA
    from kernel_campaign import elf_sizes

    profiles = {"ReleaseSmall": args.small.resolve(), "ReleaseFast": args.fast.resolve()}
    host = {"machine": platform.machine(),
            "cpu": next((x for x in Path("/proc/cpuinfo").read_text().splitlines()
                         if x.startswith("model name")), "unknown"),
            "qemu": subprocess.check_output(["qemu-system-aarch64", "--version"], text=True).splitlines()[0],
            "zig": subprocess.check_output(["zig", "version"], text=True).strip()}
    rounds = []
    with tempfile.TemporaryDirectory(prefix="nano-production-") as work:
        for memory, index, order in plan:
            results = {}
            for mode in order:
                tag = f"{memory}-{index}-{mode}"
                image = Path(work) / f"{tag}.img"
                make(image)
                original = image.read_bytes()
                transcript = io.StringIO()
                try:
                    with contextlib.redirect_stdout(transcript):
                        result = persistent_smoke.session(str(profiles[mode]), memory, image, "write", measure=True)
                    digest = validate_disk(original, image.read_bytes(), NOTE_LBA, persistent_smoke.NEW_NOTE)
                    results[mode] = {
                        "first_frame_ms": result["first_frame"]["host_ms"],
                        "first_frame_cpu_ms": result["first_frame"]["host_cpu_ms"],
                        "session_ms": result["host_ms"],
                        "session_cpu_ms": result["host_cpu_ms"],
                        "captures": result["captures"],
                        "host_tick_hz": result["host_tick_hz"],
                        "disk_sha256": digest,
                    }
                    print(f"PRODUCTION {tag}: {json.dumps(results[mode])}", flush=True)
                finally:
                    (args.logs / f"{tag}.log").write_text(transcript.getvalue())
                    image.unlink(missing_ok=True)
            rounds.append(dict(memory_mib=memory, pair=index, order=list(order), results=results))
    report = dict(schema=1, system="NanoOS-production-desktop-v1",
                  commit=os.environ.get("GITHUB_SHA") or subprocess.check_output(
                      ["git", "rev-parse", "HEAD"], text=True).strip(),
                  host=host, machine="virt-8.2 Cortex-A53 GICv2 SMP1 QEMU TCG",
                  sizes={mode: elf_sizes(path) for mode, path in profiles.items()},
                  rounds=rounds, **summarize(rounds, args.repeats),
                  limitations="Host process creation included; CPU time quantized by procfs; "
                              "QEMU TCG, not physical hardware; each boot validated pixels and full disk; "
                              "no sample removed; descriptive percentiles, not WCET.")
    args.output.write_text(json.dumps(report, indent=2, allow_nan=False)+"\n")
    for key, stats in report["metrics"].items():
        print(f"{key}: median={stats['median']:.3f} p95={stats['p95']:.3f} max={stats['max']:.3f}")
    for key, stats in report["paired_time_ratios"].items():
        print(f"{key}: median={stats['median']:.6f}")


if __name__ == "__main__":
    main()
