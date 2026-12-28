"""x86_64 TCG reference. Counter ticks are not physical CPU cycles."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from nanobench import distribution

EXPECTED=8189327137530073953
MODELS=("icount","wall")
SAMPLE=re.compile(r"NB X86 SAMPLE ([0-9a-f]{16}) ([0-9a-f]{16})")

def parse(serial):
    lines=serial.decode("ascii").splitlines()
    if len(lines)!=13 or lines[0]!="NB X86 READY 64" or lines[-1]!="NB X86 DONE":
        raise ValueError("incomplete or unexpected x86 serial protocol")
    ticks=[]
    for line in lines[1:-1]:
        m=SAMPLE.fullmatch(line)
        if not m: raise ValueError("malformed x86 sample")
        elapsed,result=map(lambda s:int(s,16),m.groups())
        if elapsed<=0 or result!=EXPECTED: raise ValueError("x86 sample/checksum failure")
        ticks.append(elapsed)
    return dict(warmup_ticks=ticks[0],samples_ticks=ticks[1:],checksum=EXPECTED)

def command(image,mode):
    if mode not in MODELS: raise ValueError("invalid clock model")
    base=["qemu-system-x86_64","-machine","pc-i440fx-8.2","-cpu","qemu64","-accel","tcg",
          "-smp","1","-m","32M","-nic","none","-display","none","-monitor","none",
          "-serial","stdio","-no-reboot","-device","isa-debug-exit,iobase=0xf4,iosize=0x04","-kernel",str(image)]
    if mode=="icount": base+=["-icount","shift=0,sleep=off"]
    return base

def report(image,boots):
    if boots<3: raise ValueError("at least three independent boots")
    results={}
    for mode in MODELS:
        runs=[]
        for i in range(boots):
            p=subprocess.run(command(image,mode),capture_output=True,timeout=20)
            if p.returncode!=33:
                raise RuntimeError(f"x86 boot {mode}/{i} exit={p.returncode}, serial={p.stdout[-1024:]!r}, stderr={p.stderr[-1024:]!r}")
            row=parse(p.stdout)
            row["boot"]=i
            runs.append(row)
        values=[x for r in runs for x in r["samples_ticks"]]
        results[mode]=dict(runs=runs,distribution_ticks=distribution(values))
    return dict(schema=1,workload="x86_64-lcg-100000-v1",iterations=100000,
                system="baremetal-x86_64",architecture="x86_64",machine="pc-i440fx-8.2",cpu="qemu64",
                memory_mib=32,accelerator="tcg",boots_per_mode=boots,
                image_sha256=hashlib.sha256(image.read_bytes()).hexdigest(),
                commit=os.environ.get("GITHUB_SHA","local"),host=dict(machine=platform.machine(),
                cpu=next((x for x in Path("/proc/cpuinfo").read_text().splitlines() if x.startswith("model name")),"unknown"),
                qemu=subprocess.check_output(["qemu-system-x86_64","--version"],text=True).splitlines()[0]),
                results=results,limitations="TSC ticks in TCG; icount model is virtual instruction-derived time, wall mode is host-dependent. Neither is hardware cycle data. Do not mix with ARM64 or compare distinct clock models.")

def main():
    p=argparse.ArgumentParser()
    p.add_argument("image",type=Path)
    p.add_argument("--boots",type=int,default=5)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    r=report(a.image,a.boots)
    a.output.write_text(json.dumps(r,indent=2,allow_nan=False)+"\n")
    for mode,v in r["results"].items():
        d=v["distribution_ticks"]
        print(f"NB X86 {mode} N={len(d['samples'])} median={d['median']} p95={d['p95']} TSC ticks")

if __name__=="__main__": main()
