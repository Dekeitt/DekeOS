"""Repeat production-ABI batches across independent boots and preserve ticks."""
import argparse
import json
import platform
import re
import subprocess
import sys
from pathlib import Path
from baremetal.syscall_protocol import OPS, CALLS
from nanobench import distribution

# With nearest-rank p95, 20 is the smallest count where one outlier is not the p95.
BOOTS=20

def summarize(boots):
    if not boots:
        raise ValueError("no syscall boots")
    frequencies = set()
    values = {op: [] for op in OPS}
    for boot in boots:
        if (boot["schema"], boot["system"], boot["calls_per_batch"]) != (1,"NanoOS-EL0",CALLS):
            raise ValueError("incompatible syscall report")
        freq = boot["frequency"]
        if type(freq) is not int or freq <= 0 or set(boot["operations"]) != set(OPS):
            raise ValueError("incomplete syscall report")
        frequencies.add(freq)
        for op in OPS:
            ticks = boot["operations"][op]["samples_ticks"]
            warmup = boot["operations"][op]["warmup_ticks"]
            if len(ticks)!=10 or any(type(t) is not int or t<=0 for t in [warmup,*ticks]):
                raise ValueError("invalid syscall samples")
            values[op].extend(t*1e9/freq/CALLS for t in ticks)
    if len(frequencies)!=1:
        raise ValueError("frequency changed between boots")
    return {op:distribution(samples) for op,samples in values.items()}

def source_commit(explicit=None):
    value=explicit if explicit is not None else subprocess.check_output(
        ["git","rev-parse","HEAD"],text=True).strip()
    if not re.fullmatch(r"[0-9a-f]{40}",value):
        raise ValueError("invalid source commit")
    return value

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("elf",type=Path)
    parser.add_argument("output",type=Path)
    parser.add_argument("--source-commit",help="SHA of archived guest source (default: current checkout)")
    args=parser.parse_args()
    commit=source_commit(args.source_commit)
    boots=[]
    for _ in range(BOOTS):
        boots.append(json.loads(subprocess.check_output([sys.executable,
                     str(Path(__file__).parent/"baremetal/run.py"),str(args.elf),"nano-syscall"],text=True)))
    metrics=summarize(boots)
    result=dict(schema=1,workload="nano-abi-v1-batches-1000",commit=commit,unit="ns/call (batch average)", boots=boots,metrics=metrics,
        host=dict(qemu=subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0],
                  machine=platform.machine(),
                  cpu=next((x for x in Path("/proc/cpuinfo").read_text().splitlines() if x.startswith("model name")),"unknown")),
        limitations="QEMU TCG, includes call wrapper, checking and loop; UART outside interval; no per-call tail or real hardware claim")
    args.output.write_text(json.dumps(result,indent=2,allow_nan=False)+"\n")
    for op,dist in metrics.items():
        print(f"NanoOS {op}: median {dist['median']:.3f} ns/call; p95 batch mean {dist['p95']:.3f} ns/call")

if __name__=="__main__":
    main()
