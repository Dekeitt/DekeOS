"""Strict guest protocol; raw data stays separate from incomparable clocks/ISAs."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import statistics

POSIX = {
    "clock": (1,1), "cpu": (1000000,449), "memory": (65024,385),
    "getpid": (1000,1000), "write-zero": (1000,1000), "yield": (1000,1000),
    "alloc-free-touch": (64,64), "alloc-after-holes": (32,32),
    "open-close": (64,64), "create-delete": (1,1),
    "fork-wait": (1,73), "exec-wait": (1,73), "fault-isolation": (1,1),
    "ipc-8": (1,8), "ipc-64": (1,64), "ipc-4096": (1,4096),
    "ipc-64-load": (1,64), "wake-idle": (1,64), "wake-load": (1,64),
    "idle-process-cpu": (1,1), "idle-sleep-wall": (1,1),
}
for size in (512,4096):
    for action in ("write","read","fsync"):
        POSIX[f"file-{action}-{size}"] = (1,size)
# Additional native NanoOS ABI paths, not aliases for POSIX getpid or process creation.
NANO = {"info-version": (1000,1000), "write-zero": (1000,1000),
        "unknown-id": (1000,1000), "open-close": (64,64),
        "file-read-16": (1,16), "file-write-512": (1,512), "file-read-512": (1,512), "cpu": (1000000,449), "memory": (65024,385)}
XV6 = {"cpu": (1000000,449), "memory": (65024,385),
       "getpid": (1000,1000), "write-zero": (1000,1000),
       "fork-wait": (1,73), "ipc-8": (1,8), "ipc-64": (1,64),
       "ipc-4096": (1,4096), "open-close": (64,64),
       "file-write-512": (1,512), "file-read-512": (1,512)}
PROFILES = {"posix-v1": (POSIX,32,"ns",True),
            "nano-v1": (NANO,32,"ns",False),
            "xv6-v1": (XV6,32,"ticks",False)}

def distribution(xs):
    if not xs or any(not math.isfinite(x) or x<0 for x in xs):
        raise ValueError("invalid observations")
    a=sorted(xs)
    def p(q): return a[math.ceil(q*len(a))-1]
    return {"count":len(a),"min":a[0],"median":statistics.median(a),
            "p95":p(.95),"p99":p(.99),"max_observed":a[-1]}

def parse(text,profile):
    defs,rounds,unit,with_fairness=PROFILES[profile]
    records={}; unavailable={}; fair={}; start=False; done=False; resolution=None
    for line in text.splitlines():
        # No shell echo or partial prefix accepted.
        if not line.startswith("NB2 "): continue
        parts=line.split()
        if done: raise ValueError("protocol after DONE")
        if parts[:2]==["NB2","START"]:
            if start or len(parts)!=5 or parts[2]!=profile or int(parts[3])!=rounds:
                raise ValueError("invalid START")
            resolution=int(parts[4])
            if resolution<=0: raise ValueError("invalid clock resolution")
            start=True
        elif not start: raise ValueError("protocol before START")
        elif parts[:2]==["NB2","S"]:
            if len(parts)!=7: raise ValueError("malformed sample")
            _,_,name,k,ops,elapsed,proof=parts
            k,ops,elapsed,proof=map(int,(k,ops,elapsed,proof))
            if name not in defs or name in unavailable or (ops,proof)!=defs[name] or elapsed<0 or not 0<=k<rounds:
                raise ValueError("invalid sample: "+name)
            rec=records.setdefault(name,{})
            if k in rec: raise ValueError("duplicate observation")
            rec[k]={"index":k,"operations":ops,"elapsed":elapsed,"proof":proof}
        elif parts[:2]==["NB2","F"]:
            if not with_fairness or len(parts)<6: raise ValueError("unexpected fairness")
            n,k,window,*counts=map(int,parts[2:])
            if n not in (1,2,4,8) or not 0<=k<3 or len(counts)!=n or window!=200000000 or any(c<0 or c%256 for c in counts):
                raise ValueError("invalid fairness observation")
            rec=fair.setdefault(n,{})
            if k in rec: raise ValueError("duplicate fairness observation")
            rec[k]={"index":k,"window_ns":window,"counts":counts,
                    "jain_index":sum(counts)**2/(n*sum(c*c for c in counts)) if any(counts) else None}
        elif parts[:2]==["NB2","NA"]:
            if profile!="posix-v1" or len(parts)!=4 or parts[2]!="fault-isolation" or parts[2] in unavailable or parts[2] in records or parts[3] not in ("no-dev-zero","no-page-size","no-prot-none-map"):
                raise ValueError("unexpected unavailable metric")
            unavailable[parts[2]]=parts[3]
        elif parts[:2]==["NB2","DONE"]:
            if parts!=["NB2","DONE",profile]: raise ValueError("invalid DONE")
            done=True
        else: raise ValueError("guest reported failure or unknown record: "+line[:120])
    if not start or not done or set(records)|set(unavailable)!=set(defs):
        raise ValueError("incomplete guest report or missing metrics")
    if any(set(a)!=set(range(rounds)) for a in records.values()):
        raise ValueError("incomplete samples")
    if with_fairness and (set(fair)!={1,2,4,8} or any(set(a)!={0,1,2} for a in fair.values())):
        raise ValueError("incomplete fairness")
    metrics={}
    for name,data in sorted(records.items()):
        raw=[data[k] for k in range(rounds)]
        # First sample warm-up; zero tick durations retained but explicitly below resolution.
        samples=[x["elapsed"]/x["operations"] for x in raw[1:]]
        metrics[name]={"unit":unit+"/operation", "clock_resolution":resolution,
                       "zero_or_below_resolution_batches":sum(x["elapsed"]<resolution for x in raw[1:]),
                       "stats":distribution(samples),"raw":raw}
    return {"profile":profile,"clock_unit":unit,"clock_resolution":resolution,
            "metrics":metrics,"unavailable":unavailable,
            "fairness":{str(n):[a[i] for i in sorted(a)] for n,a in sorted(fair.items())}}

def assemble(text,profile,system,commit,source,ram_mib=None):
    if not re.fullmatch(r"[a-f0-9]{40}",commit): raise ValueError("invalid checkout revision")
    if ram_mib is not None and (type(ram_mib)!=int or ram_mib<=0): raise ValueError("invalid RAM")
    report=parse(text,profile)
    report.update(schema="NanoBench-services-v1",system=system,commit=commit,
                  source=source,console_sha256=hashlib.sha256(text.encode()).hexdigest(),
                  configured_guest_ram_mib=ram_mib,
                  scope="Only equivalent API semantics and identical platform/clock are eligible for A/B; not physical cycles.")
    cpu=report["metrics"].get("cpu")
    # Only use a measured positive median above batch clock resolution. Configured RAM
    # is not occupied RAM; never substitute one for the other.
    if unit_is_ns(report) and cpu and ram_mib and cpu["stats"]["median"]>0 and not cpu["zero_or_below_resolution_batches"]:
        rate=1e9/cpu["stats"]["median"]
        report["efficiency"]={"cpu_iterations_per_second":rate,
            "cpu_iterations_per_second_per_configured_KiB":rate/(ram_mib*1024),
            "note":"Configured guest RAM only; not kernel residency or equivalent service capacity."}
    return report

def unit_is_ns(report): return report["clock_unit"]=="ns"

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--log",required=True,type=Path);p.add_argument("--output",required=True,type=Path)
    p.add_argument("--profile",choices=PROFILES,required=True);p.add_argument("--system",required=True)
    p.add_argument("--revision",required=True);p.add_argument("--source",required=True)
    p.add_argument("--ram-mib",type=int)
    a=p.parse_args()
    report=assemble(a.log.read_text(errors="replace"),a.profile,a.system,a.revision,a.source,a.ram_mib)
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps(report,indent=2)+"\n")
    print(f"{a.system}: {len(report['metrics'])} measured metrics; {len(report['unavailable'])} unsupported; {sum(len(x) for x in report['fairness'].values())} fairness observations")
if __name__=="__main__":main()
