"""Ten paired boots, alternating order; retain every observation."""
import json
import platform
import statistics
import subprocess
import sys
from pathlib import Path
from compute_compare import compare
from nanobench import distribution

def main():
    bare,nano,out=map(Path,sys.argv[1:])
    pairs=[]
    for i in range(10):
        order=["bare","nano"] if i%2==0 else ["nano","bare"]
        reports={}
        for mode in order:
            elf=bare if mode=="bare" else nano
            reports[mode]=json.loads(subprocess.check_output([sys.executable,str(Path(__file__).parent/"baremetal/run.py"),str(elf),mode],text=True))
        result=compare(reports["bare"],reports["nano"])
        pairs.append(dict(order=order,reports=reports,comparison=result))
        print("Pair",i+1,order,result["nano_to_bare_time_ratio"],flush=True)
    ratios=[p["comparison"]["nano_to_bare_time_ratio"] for p in pairs]
    aggregate={}
    for mode in ("bare","nano"):
        aggregate[mode]=distribution([t*1e6/p["reports"][mode]["frequency"] for p in pairs for t in p["reports"][mode]["samples_ticks"]])
    host=Path("/proc/cpuinfo").read_text().splitlines()
    result=dict(schema=1,pairs=pairs,aggregate=aggregate,paired_ratios=ratios,median_paired_ratio=statistics.median(ratios),host=dict(machine=platform.machine(),cpu=next((x for x in host if x.startswith("model name")),"unknown"),qemu=subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0]),limitations="TCG; different MMU/cache/IRQ configurations; samples within a boot are correlated")
    out.write_text(json.dumps(result,indent=2,allow_nan=False)+"\n")
    print("Median paired NanoOS/bare ratio:",result["median_paired_ratio"])

if __name__=="__main__": main()
