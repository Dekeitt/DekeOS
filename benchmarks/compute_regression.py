"""A same-platform trend report built from validated raw compute/syscall runs."""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import statistics
from compute_matrix import orders,summarize as matrix_summary
from syscall_campaign import BOOTS,summarize as syscall_summary
from nanobench import compare,distribution

# Six permutations x4 = 24 rounds: one noisy round is not the p95.
REPEATS=4

def make_report(matrix,syscalls,commit):
    modes=["bare-mmu","bare","nano"]
    if (matrix["schema"],matrix["workload"],matrix["reference"],matrix["repeats"])!=(1,"arm64-lcg-100000-v1","bare-mmu",REPEATS):
        raise ValueError("matrix identity mismatch")
    if Counter(tuple(r["order"]) for r in matrix["rounds"])!=Counter(orders(modes,REPEATS)):
        raise ValueError("unbalanced matrix")
    if (syscalls["schema"],syscalls["workload"],syscalls["commit"])!=(1,"nano-abi-v1-batches-1000",commit):
        raise ValueError("syscall report identity mismatch")
    if matrix["host"]!=syscalls["host"] or len(syscalls["boots"])!=BOOTS:
        raise ValueError("host or boot-count mismatch")
    m=matrix_summary(matrix["rounds"],modes)
    s=syscall_summary(syscalls["boots"])
    if any(b["frequency"]!=m["frequency"] for b in syscalls["boots"]):
        raise ValueError("frequency mismatch")
    metrics={}
    def add(key,values,unit):
        metrics[key]=dict(unit=unit,deterministic=False,**distribution(values))
    for mode in modes:
        add("compute/"+mode+"/boot-median",[
            statistics.median(t*1e6/m["frequency"] for t in r["reports"][mode]["samples_ticks"])
            for r in matrix["rounds"]],"us")
    for mode in modes[1:]:
        add("compute/"+mode+"/paired-ratio",m["ratios"][mode]["per_round"],"ratio")
    for op in s:
        add("syscall/"+op+"/boot-median",[
            statistics.median(b["operations"][op]["samples_ticks"])*1e9/b["frequency"]/b["calls_per_batch"]
            for b in syscalls["boots"]],"ns/call")
    platform=json.dumps(matrix["host"],sort_keys=True)+"/virt-8.2 cortex-a53 TCG Zig 0.15.2/32MiB/ReleaseSmall"
    # The tail depends on the sample count: never compare different campaign sizes.
    platform+=f"/{len(matrix['rounds'])} rounds/{len(syscalls['boots'])} syscall boots"
    return dict(schema=1,system="NanoOS-compute-trends-v1",commit=commit,platform=platform,metrics=metrics,
                detail="Median per independent boot or paired round; p95 across boot medians/paired ratios, not individual latency")

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--matrix",type=Path,required=True)
    p.add_argument("--syscalls",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--baseline",type=Path)
    p.add_argument("--commit",default=os.environ.get("GITHUB_SHA"),required=not os.environ.get("GITHUB_SHA"))
    a=p.parse_args()
    report=make_report(json.loads(a.matrix.read_text()),json.loads(a.syscalls.read_text()),a.commit)
    a.output.write_text(json.dumps(report,indent=2,allow_nan=False)+"\n")
    for k,m in report["metrics"].items(): print(f"NB TREND {k} median={m['median']:.6f} p95={m['p95']:.6f} {m['unit']}")
    if a.baseline:
        base=json.loads(a.baseline.read_text())
        if base["system"]!=report["system"] or base["schema"]!=report["schema"]:
            raise ValueError("baseline identity mismatch")
        if base["platform"]!=report["platform"]:
            print("WARN: platform or campaign size changed; compute timing trend skipped")
            return
        findings=compare(base,report)
        for finding in findings: print(*finding)
        if any(f[0]=="FAIL" for f in findings): raise SystemExit(1)

if __name__=="__main__":
    main()
