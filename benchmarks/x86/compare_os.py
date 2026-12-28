"""Paired x86_64 BareMetal OS vs original bare reference; two distinct clocks."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import statistics
import subprocess
from run import parse,MODELS

def guest_command(image,system,mode):
    if system not in ("bare","baremetal-os") or mode not in MODELS:
        raise ValueError("unrecognized system or clock")
    cmd=["qemu-system-x86_64","-machine","pc-q35-8.2","-cpu","Westmere","-accel","tcg",
         "-smp","1","-m","256M","-nic","none","-vga","none","-display","none","-monitor","none",
         "-serial","stdio","-no-reboot","-device","isa-debug-exit,iobase=0xf4,iosize=0x04"]
    if mode=="icount": cmd+=["-icount","shift=0,sleep=off"]
    if system=="bare": cmd+=["-kernel",str(image)]
    else: cmd+=["-drive",f"if=none,id=disk,file={image},format=raw,snapshot=on","-device","virtio-blk-pci,drive=disk","-boot","order=c"]
    return cmd

def guest_parse(serial,system):
    if system=="bare": return parse(serial)
    # BareMetal OS prints its own boot transcript. Keep only the benchmark
    # protocol, which must be complete, ordered and checksum-valid.
    lines=serial.splitlines()
    markers=[line for line in lines if line.startswith(b"NB X86")]
    return parse(b"\n".join(markers)+b"\n")

def boot(image,system,mode,log):
    try:
        p=subprocess.run(guest_command(image,system,mode),capture_output=True,timeout=40)
        log.write_bytes(p.stdout+b"\n--- QEMU stderr ---\n"+p.stderr)
    except subprocess.TimeoutExpired as e:
        log.write_bytes((e.stdout or b"")+b"\n--- QEMU stderr ---\n"+(e.stderr or b""))
        raise
    if p.returncode!=33: raise RuntimeError(f"{system}/{mode} exit {p.returncode}; see {log}")
    return guest_parse(p.stdout,system)

def run(bare,os_image,output,logs,rounds):
    if rounds<4 or rounds%2: raise ValueError("even number of rounds >= 4")
    logs.mkdir(parents=True,exist_ok=True)
    results={}
    images={"bare":bare,"baremetal-os":os_image}
    for mode in MODELS:
        rows=[];ratios=[]
        for i in range(rounds):
            order=list(images) if i%2==0 else list(reversed(images))
            reports={s:boot(images[s],s,mode,logs/f"{mode}-{i}-{s}.log") for s in order}
            ratio=statistics.median(reports["baremetal-os"]["samples_ticks"])/statistics.median(reports["bare"]["samples_ticks"])
            rows.append(dict(order=order,reports=reports,paired_time_ratio=ratio))
            ratios.append(ratio)
            print(f"NB X86 OS {mode} round={i+1} order={','.join(order)} ratio={ratio:.6f}",flush=True)
        results[mode]=dict(rounds=rows,median_paired_time_ratio=statistics.median(ratios))
        print(f"NB X86 OS {mode} median_paired_time_ratio={results[mode]['median_paired_time_ratio']:.6f}",flush=True)
    output.write_text(json.dumps(dict(schema=1,workload="x86_64-lcg-100000-v1",machine="pc-q35-8.2",cpu="Westmere",
        memory_mib=256,accelerator="tcg",commit=os.environ.get("GITHUB_SHA","local"),results=results,
        images={s:hashlib.sha256(p.read_bytes()).hexdigest() for s,p in images.items()},
        host=dict(machine=platform.machine(),cpu=next((x for x in Path("/proc/cpuinfo").read_text().splitlines() if x.startswith("model name")),"unknown"),
        qemu=subprocess.check_output(["qemu-system-x86_64","--version"],text=True).splitlines()[0]),
        limitations="Shared x86_64 compute and TSC harness, privileged payload with IRQ masked, direct serial, different boot paths and page tables. TCG virtual TSC ticks, not hardware performance. Separate clock modes."),indent=2,allow_nan=False)+"\n")

def main():
    p=argparse.ArgumentParser()
    for name in ("bare","os-image","output","logs"): p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--rounds",type=int,default=6)
    a=p.parse_args()
    run(a.bare,a.os_image,a.output,a.logs,a.rounds)
if __name__=="__main__": main()
