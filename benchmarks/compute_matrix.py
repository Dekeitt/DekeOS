"""Balanced same-runner compute campaign; independent boots, no dropped samples."""
import argparse
import itertools
import json
import platform
import statistics
import subprocess
import sys
from pathlib import Path
from nanobench import distribution

SYSTEMS = {"bare": "baremetal-arm64", "bare-mmu": "baremetal-arm64-mmu",
           "nano": "NanoOS-EL0", "zephyr": "Zephyr", "freertos": "FreeRTOS", "threadx": "ThreadX"}
EXPECTED = 8189327137530073953
# Diagnostic only: a large between-boot spread weighs against a speed ranking.
BOOT_SPREAD_WARNING = 1.5

def validate(report, mode):
    if (report["system"], report["iterations"], report["checksum"]) != (SYSTEMS[mode], 100000, EXPECTED):
        raise ValueError("workload identity mismatch")
    ticks, freq = report["samples_ticks"], report["frequency"]
    if type(freq) is not int or freq <= 0 or len(ticks) != 10 or any(type(t) is not int or t <= 0 for t in ticks):
        raise ValueError("invalid samples")
    return [t*1e6/freq for t in ticks]

def orders(modes, repeats):
    # All permutations for the three-profile experiment; balance order and position.
    if len(modes) not in (2, 3) or len(set(modes)) != len(modes) or repeats < 1:
        raise ValueError("expected two or three distinct profiles and positive repeats")
    return list(itertools.permutations(modes)) * repeats

def summarize(rounds, modes):
    ref = modes[0]
    all_samples = {mode: [] for mode in modes}
    ratios = {mode: [] for mode in modes[1:]}
    direct_ratios = {(a, b): [] for a, b in itertools.combinations(modes, 2)}
    boot_medians = {mode: [] for mode in modes}
    frequencies = set()
    for entry in rounds:
        reports = entry["reports"]
        if set(reports) != set(modes) or sorted(entry["order"]) != sorted(modes):
            raise ValueError("incomplete round")
        medians = {}
        for mode in modes:
            sample = validate(reports[mode], mode)
            frequencies.add(reports[mode]["frequency"])
            all_samples[mode].extend(sample)
            medians[mode] = statistics.median(sample)
            boot_medians[mode].append(medians[mode])
        for mode in modes[1:]:
            ratios[mode].append(medians[mode] / medians[ref])
        for (a, b), values in direct_ratios.items():
            values.append(medians[b] / medians[a])
    if len(frequencies) != 1:
        raise ValueError("counter frequency mismatch")
    boot_spread = {mode: max(values) / min(values) for mode, values in boot_medians.items()}
    unstable = [mode for mode, spread in boot_spread.items() if spread > BOOT_SPREAD_WARNING]
    return {
        "timing_quality": {
            "boot_median_max_over_min": boot_spread,
            "warning_threshold": BOOT_SPREAD_WARNING,
            "unstable_profiles": unstable,
            "ranking_caution": bool(unstable),
            "limitations": "Descriptive diagnostic, not a significance test or an automatic failure; no observations removed.",
        },
        "frequency": frequencies.pop(),
        "reference": ref,
        "rounds": rounds,
        "aggregate_us": {m: distribution(v) for m,v in all_samples.items()},
        "pairwise_time_ratios": {f"{b}/{a}": distribution(values) for (a, b), values in direct_ratios.items()},
        "ratios": {m: {"per_round": v, "median": statistics.median(v),
                        "relative_throughput": 1/statistics.median(v)} for m,v in ratios.items()},
    }

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--profile", action="append", required=True, help="mode=ELF; first mode is reference")
    p.add_argument("--repeats", type=int, default=2)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    pairs = [p.split("=", 1) for p in args.profile]
    profiles = dict(pairs)
    if len(profiles) != len(pairs) or not set(profiles) <= SYSTEMS.keys():
        raise ValueError("unknown or duplicate profile")
    modes = list(profiles)
    rounds = []
    for order in orders(modes, args.repeats):
        reports = {}
        for mode in order:
            reports[mode] = json.loads(subprocess.check_output(
                [sys.executable, str(Path(__file__).parent/"baremetal/run.py"), profiles[mode], mode], text=True))
            validate(reports[mode], mode)
        rounds.append(dict(order=list(order), reports=reports))
        print("Round", len(rounds), ",".join(order), flush=True)
    summary = summarize(rounds, modes)
    summary.update(schema=1, workload="arm64-lcg-100000-v1", repeats=args.repeats,
                   host=dict(machine=platform.machine(),
                             cpu=next((x for x in Path("/proc/cpuinfo").read_text().splitlines() if x.startswith("model name")), "unknown"),
                             qemu=subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0]),
                   limitations="TCG; machine/RAM profiles may differ (see each raw report); differing exception levels, IRQ policy and translation granularity; not hardware cycles; samples per boot correlated")
    args.output.write_text(json.dumps(summary, indent=2, allow_nan=False)+"\n")
    quality = summary["timing_quality"]
    for mode, spread in quality["boot_median_max_over_min"].items():
        print(f"{mode} boot median max/min: {spread:.6f}")
    if quality["ranking_caution"]:
        print("WARN: large between-boot timing variation in " + ", ".join(quality["unstable_profiles"]) +
              "; retain samples, do not assert a stable speed ranking from this campaign.")
    for mode, stats in summary["aggregate_us"].items():
        print(f"{mode} aggregate microseconds: median={stats['median']:.3f} p95={stats['p95']:.3f} p99={stats['p99']:.3f} max={stats['max']:.3f} n={len(stats['samples'])}")
    for pair, stats in summary["pairwise_time_ratios"].items():
        print(f"{pair} direct paired time ratio: median={stats['median']:.6f} p95={stats['p95']:.6f}")
    for mode, ratio in summary["ratios"].items():
        print(f"{mode}/{summary['reference']} median paired time ratio: {ratio['median']:.6f}")

if __name__ == "__main__":
    main()
