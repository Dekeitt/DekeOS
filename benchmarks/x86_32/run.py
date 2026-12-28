"""IA-32 bare/Kolibri campaigns. Never mix with x86_64 or ARM64 timings."""
import argparse
import hashlib
import json
import os
import platform
from pathlib import Path
import re
import selectors
import statistics
import subprocess
import time
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from nanobench import distribution
from fetch_image import VERSION as KOLIBRI_VERSION
EXPECTED=8189327137530073953
SAMPLE=re.compile(rb"NB X86 SAMPLE ([0-9a-f]{16}) ([0-9a-f]{16})")
CLOCKS=("icount","wall")

def parse(raw,system):
    if system not in ("bare","kolibri"): raise ValueError("unknown system")
    lines=[x for x in raw.splitlines() if x.startswith(b"NB X86")]
    ready=b"NB X86 READY 32 "+(b"0" if system=="bare" else b"3")
    if len(lines)!=13 or lines[0]!=ready or lines[-1]!=b"NB X86 DONE": raise ValueError("missing protocol or incorrect privilege")
    ticks=[]
    for line in lines[1:-1]:
        m=SAMPLE.fullmatch(line)
        if not m: raise ValueError("invalid sample")
        elapsed,result=(int(x,16) for x in m.groups())
        if elapsed<=0 or result!=EXPECTED: raise ValueError("checksum or counter")
        ticks.append(elapsed)
    return dict(warmup=ticks[0],ticks=ticks[1:],checksum=EXPECTED,cpl=0 if system=="bare" else 3)

def cmd(path,system,clock):
    if clock not in CLOCKS or system not in ("bare","kolibri"): raise ValueError("invalid profile")
    args=["qemu-system-i386","-machine","pc-i440fx-8.2","-cpu","Westmere","-accel","tcg",
          "-smp","1","-m","32M","-nic","none","-display","none","-monitor","none","-serial","none",
          "-debugcon","stdio","-global","isa-debugcon.iobase=0xe0","-no-reboot"]
    if clock=="icount": args+=["-icount","shift=0,sleep=off"]
    if system=="bare": args+=["-kernel",str(path)]
    else: args+=["-drive",f"file={path},if=floppy,format=raw,snapshot=on","-boot","order=a"]
    return args

def boot(path,system,clock,log):
    raw=bytearray()
    with log.with_suffix(".stderr").open("wb") as err:
        p=subprocess.Popen(cmd(path,system,clock),stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=err)
        try:
            with selectors.DefaultSelector() as sel:
                sel.register(p.stdout,selectors.EVENT_READ)
                deadline=time.monotonic()+75
                while b"NB X86 DONE\n" not in raw:
                    remaining=deadline-time.monotonic()
                    if remaining<=0 or not sel.select(remaining): raise TimeoutError(f"{system}/{clock}: benchmark timeout")
                    chunk=os.read(p.stdout.fileno(),4096)
                    if not chunk: raise RuntimeError(f"{system}/{clock}: guest exited before completion")
                    raw.extend(chunk)
                    if len(raw)>1000000: raise ValueError("serial output cap")
            return parse(bytes(raw),system)
        finally:
            if p.poll() is None: p.kill()
            p.wait()
            log.write_bytes(raw)

def campaign(bare,kolibri,logs,output,rounds,trend_directory=None):
    if rounds<4 or rounds%2: raise ValueError("even rounds >=4")
    logs.mkdir(parents=True,exist_ok=True)
    systems={"bare":bare}
    if kolibri: systems["kolibri"]=kolibri
    result={}
    for clock in CLOCKS:
        rows=[];ratios=[]
        for i in range(rounds):
            order=list(systems) if i%2==0 else list(reversed(systems))
            reports={s:boot(systems[s],s,clock,logs/f"{clock}-{i}-{s}.log") for s in order}
            rows.append(dict(order=order,reports=reports))
            if kolibri: ratios.append(statistics.median(reports["kolibri"]["ticks"])/statistics.median(reports["bare"]["ticks"]))
        result[clock]=dict(rounds=rows,metrics={s:distribution([t for r in rows for t in r["reports"][s]["ticks"]]) for s in systems})
        for s,m in result[clock]["metrics"].items(): print(f"NB IA32 {clock} {s} n={len(m['samples'])} median={m['median']} p95={m['p95']}")
        if ratios:
            result[clock]["paired_ratios"]=ratios
            print(f"NB IA32 {clock} paired_ratio={statistics.median(ratios):.6f}")
    report=dict(schema=1,workload="ia32-lcg64-100000-v1",machine="pc-i440fx-8.2 Westmere 1CPU 32MiB TCG",
        commit=os.environ.get("GITHUB_SHA","local"),qemu=subprocess.check_output(["qemu-system-i386","--version"],text=True).splitlines()[0],
        images={s:hashlib.sha256(p.read_bytes()).hexdigest() for s,p in systems.items()},results=result,
        limitations="32-bit code uses 64-bit arithmetic via two registers; bare interrupts masked, Kolibri native user app CPL3 and preemption enabled; TSC ticks, never hardware cycles or cross-ISA ranking.")
    output.write_text(json.dumps(report,indent=2,allow_nan=False)+"\n")
    if trend_directory:
        trend_directory.mkdir(parents=True,exist_ok=True)
        host=dict(machine=platform.machine(),cpu=next((x for x in Path("/proc/cpuinfo").read_text().splitlines() if x.startswith("model name")),"unknown"))
        for clock,record in result.items():
            metrics={s+"/tsc":dict(unit="guest TSC ticks",deterministic=False,**m) for s,m in record["metrics"].items()}
            if "paired_ratios" in record: metrics["kolibri/bare/paired-ratio"]=dict(unit="ratio",deterministic=False,**distribution(record["paired_ratios"]))
            profile=dict(host=host,qemu=report["qemu"],machine=report["machine"],clock=clock,workload=report["workload"],kolibri=KOLIBRI_VERSION if kolibri else None)
            trend=dict(schema=1,system="NanoBench-IA32-"+clock+"-v1",commit=report["commit"],platform=json.dumps(profile,sort_keys=True),metrics=metrics)
            (trend_directory/(clock+".json")).write_text(json.dumps(trend,indent=2,allow_nan=False)+"\n")

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("bare","logs","output"): p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--kolibri",type=Path)
    p.add_argument("--rounds",type=int,default=4)
    p.add_argument("--trend-directory",type=Path)
    a=p.parse_args()
    campaign(a.bare,a.kolibri,a.logs,a.output,a.rounds,a.trend_directory)
