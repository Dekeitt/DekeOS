"""A/B espera GPU: mismo daño preciso, comandos y capturas QMP exactas."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile

from check_elf import check
from gpu_performance import strips, session
from make_fat16 import make
from performance import capture
from persistent_smoke import command, NO_KICK

CMD=rb"GPU CMD seq=(\d+) kind=(\d+) fence=(\d+) probes=(\d+) waits=(\d+) irq=(\d+) ticks=(\d+)\r?\n"
COUNTS=rb"GPU IRQ total=(\d+) used=(\d+) config=(\d+) empty=(\d+)\r?\n"
DEADLINE=rb"GPU DEADLINE elapsed=(\d+) limit=(\d+) irq=1 ctl=0\r?\n"


def parse(serial,backend,hz):
    assert hz>0 and b"GPU WAIT backend="+backend.encode() in serial
    rows=[]
    for match in re.finditer(CMD,serial):
        seq,kind,fence,probes,waits,irqs,ticks=map(int,match.groups())
        assert seq==fence==len(rows)+1 and 256<=kind<=263 and probes>=1 and ticks>0
        if backend=="irq": assert probes==waits+1
        else: assert waits==irqs==0
        rows.append(dict(seq=seq,kind=kind,fence=fence,probes=probes,waits=waits,irq=irqs,ticks=ticks,guest_ms=ticks*1000/hz))
    assert [r["kind"] for r in rows[:4]]==[256,257,262,259]
    assert [r["kind"] for r in rows[-3:]]==[259,263,258]
    assert all(r["kind"] in (260,261) for r in rows[4:-3])
    irq=None
    if backend=="irq":
        irq=dict(zip(("total","used","config","empty"),map(int,re.search(COUNTS,serial).groups())))
        assert irq["used"]>0 and irq["config"]==0 and irq["total"]>=irq["used"]
    return {"commands":rows,"irq":irq}


def run(kernel,memory,backend):
    observed=session(kernel,memory,"precise",measure=True)
    observed.update(parse(observed.pop("serial"),backend,observed["frequency"]))
    expected=[]
    for frame in observed["samples"]:
        expected += [261]*strips(frame["regions"])+[260]
    assert [r["kind"] for r in observed["commands"][4:-3]]==expected
    return observed


def compare(a,b):
    assert a["captures"]==b["captures"] and a["dynamic_pages"]==b["dynamic_pages"]==37
    def frame_signature(d):
        return [{k:r[k] for k in ("seq","workload","batches","draws","fill_pixels","commands","bytes","flush_pixels","regions")} for r in d["samples"]]
    assert frame_signature(a)==frame_signature(b)
    assert [(r["kind"],r["fence"]) for r in a["commands"]]==[(r["kind"],r["fence"]) for r in b["commands"]]


def timeout_probe(kernel,memory):
    with tempfile.TemporaryDirectory(prefix="nano-gpu-deadline-") as tmp:
        image=Path(tmp)/"disk.img";make(image);before=image.read_bytes()
        data,host_ms=capture(command(kernel,memory,image,True)+NO_KICK,b"NANO_GPU_TIMEOUT_OK",timeout=12)
        hz=int(re.search(rb"TIMER: frequency=(\d+) Hz",data)[1])
        elapsed,limit=map(int,re.search(DEADLINE,data).groups())
        assert elapsed>=limit==3*hz
        retained,empty=map(int,re.search(rb"GPU TIMEOUT retained=(\d+) retry=denied fence=4 empty=(\d+)",data).groups())
        assert retained==9 and empty>=1
        initial,restored=map(int,re.search(rb"GPU TIMEOUT reset=ok initial=(\d+) restored=(\d+)",data).groups())
        assert initial==restored and b"PERSIST: mounted" not in data and b"APPS: contexts=" not in data
        assert image.read_bytes()==before
        return {"frequency":hz,"elapsed_ms":elapsed*1000/hz,"limit_ms":limit*1000/hz,"host_ms":host_ms,
                "initial":initial,"restored":restored,"retained_pages":retained,"empty_irq":empty,"irq":1,"ctl":0}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--poll",required=True);p.add_argument("--irq",required=True);p.add_argument("--timeout",required=True)
    p.add_argument("--memory",type=int,nargs="+",default=[8,32,64]);p.add_argument("--label",default="ReleaseSmall")
    a=p.parse_args()
    for kernel in (a.poll,a.irq,a.timeout): check(Path(kernel).read_bytes())
    print("GPU WAIT ENV",a.label,subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0],flush=True)
    for i,memory in enumerate(a.memory):
        order=(("poll",a.poll),("irq",a.irq))
        if i%2:order=order[::-1]
        results={}
        for backend,kernel in order:
            data=run(kernel,memory,backend);results[backend]=data
            print("GPU WAIT BENCH",a.label,memory,backend,json.dumps(data,separators=(",",":")),flush=True)
        compare(results["poll"],results["irq"])
    print("GPU WAIT TIMEOUT",a.label,min(a.memory),json.dumps(timeout_probe(a.timeout,min(a.memory)),separators=(",",":")),flush=True)
    print("GPU WAIT OK",a.label,flush=True)


if __name__=="__main__": main()
