"""Explicit ARM64 hardware-assisted benchmark profile; never silently falls back to TCG."""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import statistics
import subprocess
import sys
from nanobench import distribution
from compute_matrix import orders,summarize

def host_identity():
    if platform.machine() != "aarch64":
        raise RuntimeError("native AArch64 Linux runner required")
    if not os.access("/dev/kvm",os.R_OK|os.W_OK):
        raise RuntimeError("read/write /dev/kvm required; no TCG fallback")
    hw=os.environ.get("NANOBENCH_HARDWARE_ID","")
    if not re.fullmatch(r"[A-Za-z0-9._-]{3,64}",hw):
        raise ValueError("set a stable NANOBENCH_HARDWARE_ID (non-secret, unique to this board/configuration)")
    zig=subprocess.check_output(["zig","version"],text=True).strip()
    if zig!="0.15.2": raise ValueError("Zig 0.15.2 required")
    cpuinfo=Path("/proc/cpuinfo").read_text().splitlines()
    cpu=sorted({x.strip() for x in cpuinfo if x.startswith(("CPU implementer","CPU architecture","CPU variant","CPU part","CPU revision","model name","Hardware"))})
    if not cpu: raise RuntimeError("missing CPU identity")
    governors=sorted({p.read_text().strip() for p in Path("/sys/devices/system/cpu").glob("cpu*/cpufreq/scaling_governor")})
    return dict(hardware_id=hw,machine=platform.machine(),cpu=cpu,governors=governors,
        linux=platform.release(),qemu=subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0],zig=zig,
        machine_profile="virt-8.2 GICv2 32MiB 1vCPU",accel="kvm",cpu_model="host")

def kvm_command(cmd):
    if cmd.count("-cpu")!=1 or cmd[cmd.index("-cpu")+1]!="cortex-a53" or "-accel" in cmd:
        raise ValueError("unexpected base QEMU command")
    cmd=list(cmd)
    cmd[cmd.index("-cpu")+1]="host"
    return cmd

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--bare",type=Path,required=True)
    p.add_argument("--bare-mmu",type=Path,required=True)
    p.add_argument("--nano",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    host=host_identity()
    modes=["bare-mmu","bare","nano"]
    images={"bare-mmu":a.bare_mmu,"bare":a.bare,"nano":a.nano}
    rounds=[]
    for order in orders(modes,2):
        data={}
        for mode in order:
            r=json.loads(subprocess.check_output([sys.executable,str(Path(__file__).parent/"baremetal/run.py"),str(images[mode]),mode,"--kvm"],text=True))
            if r.get("accel")!="kvm" or r.get("cpu")!="host": raise ValueError("wrong accelerator")
            data[mode]=r
        rounds.append(dict(order=list(order),reports=data))
        print("ARM64 KVM ROUND",len(rounds),",".join(order),flush=True)
    summary=summarize(rounds,modes)
    metrics={}
    for mode in modes:
        metrics["compute/"+mode+"/boot-median"]=dict(unit="us",deterministic=False,**distribution([
            statistics.median(t*1e6/summary["frequency"] for t in r["reports"][mode]["samples_ticks"]) for r in rounds]))
    for mode,r in summary["ratios"].items():
        metrics["compute/"+mode+"/paired-ratio"]=dict(unit="ratio",deterministic=False,**distribution(r["per_round"]))
    report=dict(schema=1,system="NanoOS-ARM64-KVM-compute-v1",commit=os.environ.get("GITHUB_SHA") or subprocess.check_output(["git","rev-parse","HEAD"],text=True).strip(),
        platform=json.dumps(host,sort_keys=True),metrics=metrics,raw=summary,
        limitations="Physical ARM64 CPU via KVM guest; virtual GIC/devices, host scheduling and frequency scaling. Not native board boot or hard real-time certification.")
    a.output.write_text(json.dumps(report,indent=2,allow_nan=False)+"\n")
    for mode,r in summary["ratios"].items(): print(mode,"median paired ratio",r["median"])
if __name__=="__main__": main()
