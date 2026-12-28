"""Same-runner RTOS synchronization and timer-service latency campaigns."""
import argparse
import itertools
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import selectors
import subprocess
import sys
import time
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from nanobench import distribution
SYSTEMS=("freertos","threadx","zephyr")
RTT=129
IRQ=21

def parse(raw,load="idle"):
    loads=re.findall(rb"^NB LAT LOAD (\d+)\r?$",raw,re.M)
    if len(loads)!=1 or (int(loads[0])>0)!=(load=="cpu"): raise ValueError("missing/inconsistent background load proof")
    f=re.findall(rb"^NB LAT FREQ (\d+)\r?$",raw,re.M)
    d=re.findall(rb"^NB LAT DONE (\d+)\r?$",raw,re.M)
    r=[tuple(map(int,m)) for m in re.findall(rb"^NB LAT RTT (\d+) (\d+)\r?$",raw,re.M)]
    q=[tuple(map(int,m)) for m in re.findall(rb"^NB LAT IRQ (\d+) (\d+) (\d+)\r?$",raw,re.M)]
    if f==[] or len(f)!=1 or int(f[0])<10 or d!=[str(RTT).encode()] or b"NB LAT FAIL" in raw or b"NB RTOS FAIL" in raw: raise ValueError("invalid frequency, proof or fatal marker")
    if [i for i,*_ in r]!=list(range(RTT)) or any(t<=0 for _,t in r): raise ValueError("invalid RTT sequence")
    if [i for i,*_ in q]!=list(range(IRQ)) or any(v<=0 for _,v,_ in q) or any(t2<=t1 for (_,t1,_),(_,t2,_) in zip(q,q[1:])): raise ValueError("invalid IRQ sequence")
    return dict(frequency=int(f[0]),rtt_ticks=[t for _,t in r],irq_ticks=[t for _,t,_ in q],irq_wake_ticks=[t for _,_,t in q],peer_turns=RTT,background_laps=int(loads[0]))

def summarize(rows):
    if not rows or len({r["frequency"] for r in rows})!=1: raise ValueError("frequency changed")
    f=rows[0]["frequency"]
    rtt=[t*1e6/f for r in rows for t in r["rtt_ticks"][1:]]
    wake=[t*1e6/f for r in rows for t in r["irq_wake_ticks"][1:]]
    periods=[(y-x)*1e6/f for r in rows for x,y in zip(r["irq_ticks"],r["irq_ticks"][1:])]
    jitter=[abs(t-100000) for t in periods]
    return dict(semaphore_roundtrip_us=distribution(rtt),timer_service_to_thread_us=distribution(wake),
        timer_period_us=distribution(periods),absolute_period_error_us=distribution(jitter),
        periods_above_150ms=sum(t>150000 for t in periods))

def boot(system,image,log,load="idle"):
    gic=3 if system=="zephyr" else 2
    memory=128 if system=="zephyr" else 32
    cmd=["qemu-system-aarch64","-machine",f"virt-8.2,virtualization=off,secure=off,gic-version={gic}",
        "-cpu","cortex-a53","-accel","tcg","-smp","1","-m",f"{memory}M","-nic","none","-no-reboot","-display","none","-monitor","none","-serial","stdio","-kernel",str(image)]
    p=subprocess.Popen(cmd,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    buf=bytearray()
    try:
        with selectors.DefaultSelector() as sel:
            sel.register(p.stdout,selectors.EVENT_READ)
            deadline=time.monotonic()+25
            while not re.search(rb"^NB LAT DONE \d+\r?\n",buf,re.M):
                remaining=deadline-time.monotonic()
                if remaining<=0 or not sel.select(remaining): raise TimeoutError(f"{system} timer/handoff timeout")
                chunk=os.read(p.stdout.fileno(),4096)
                if not chunk: raise RuntimeError(f"{system} exited")
                buf.extend(chunk)
                if len(buf)>1000000 or re.search(rb"^NB (?:LAT|RTOS) FAIL[^\n]*\n",buf,re.M): raise ValueError(f"{system} output/fault")
        return parse(bytes(buf),load)
    except Exception:
        print(system,"last guest serial:",bytes(buf[-2000:]).decode(errors="replace"),file=sys.stderr)
        raise
    finally:
        if p.poll() is None: p.kill()
        p.wait()
        log.write_bytes(buf)

def main():
    p=argparse.ArgumentParser()
    for s in SYSTEMS: p.add_argument("--"+s,type=Path,required=True)
    p.add_argument("--logs",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--load",choices=("idle","cpu"),default="idle")
    p.add_argument("--trend",type=Path)
    p.add_argument("--zephyr-revisions",type=Path)
    a=p.parse_args()
    if a.trend and not a.zephyr_revisions: raise ValueError("trend requires pinned actual Zephyr revisions")
    a.logs.mkdir(parents=True,exist_ok=True)
    rounds=[]
    for i,order in enumerate(itertools.permutations(SYSTEMS)):
        data={s:boot(s,getattr(a,s),a.logs/f"{i}-{s}.log",a.load) for s in order}
        rounds.append(dict(order=list(order),reports=data))
        print("NB LAT ROUND",i+1,",".join(order),flush=True)
    if len({r["frequency"] for bootset in rounds for r in bootset["reports"].values()})!=1: raise ValueError("counter frequency differs")
    results={s:summarize([r["reports"][s] for r in rounds]) for s in SYSTEMS}
    for s,metrics in results.items():
        for name,value in metrics.items():
            if isinstance(value,dict): print(f"NB LAT {s} {name} n={len(value['samples'])} median={value['median']:.3f} p95={value['p95']:.3f} p99={value['p99']:.3f} max={value['max']:.3f}")
    report=dict(schema=1,workload="rtos-semaphore-timer-10hz-v2",load=a.load,commit=os.environ.get("GITHUB_SHA","local"),profiles={s:dict(gic=3 if s=="zephyr" else 2,memory_mib=128 if s=="zephyr" else 32) for s in SYSTEMS},
        host=dict(machine=platform.machine(),cpu=next((x for x in Path("/proc/cpuinfo").read_text().splitlines() if x.startswith("model name")),"unknown"),qemu=subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0]),
        rounds=rounds,metrics=results,limitations="Six balanced same-runner rounds. Timer event is board IRQ dispatch for FreeRTOS/ThreadX and timer callback in interrupt context for Zephyr, not common vector entry. RTT includes semaphore operations and two handoffs; no bare scheduler-switch-only claim. Differences in GIC/RAM/MMU; TCG jitter does not certify physical deadlines. Observed maxima only. CPU load is a continuously runnable lower-priority worker using the identical verified LCG; completed laps prove load in the timer waiting phase, not during the two higher-priority semaphore handoffs.")
    a.output.write_text(json.dumps(report,indent=2,allow_nan=False)+"\n")
    if a.trend:
        metrics={s+"/"+k:dict(unit="us",deterministic=False,**d) for s,m in results.items() for k,d in m.items() if isinstance(d,dict) and k!="timer_period_us"}
        build=dict(freertos="dbf70559b27d39c1fdb68dfb9a32140b6a6777a0",threadx="06dabb0ad0403f59889ce85eeb3d48dbd9d3759b",zephyr=hashlib.sha256(a.zephyr_revisions.read_bytes()).hexdigest(),gcc=subprocess.check_output(["aarch64-linux-gnu-gcc","--version"],text=True).splitlines()[0])
        trend=dict(schema=1,system="NanoBench-RTOS-latency-"+a.load+"-v2",commit=report["commit"],platform=json.dumps(dict(host=report["host"],profiles=report["profiles"],build=build,workload=report["workload"],load=a.load,accel="tcg",cpu="cortex-a53"),sort_keys=True),metrics=metrics)
        a.trend.write_text(json.dumps(trend,indent=2,allow_nan=False)+"\n")
if __name__=="__main__": main()
