"""A/B de reposo IRQ: reloj y despertares invitado, CPU host por separado."""
import argparse
import json
import os
from pathlib import Path
import re
import select
import socket
import subprocess
import tempfile
import time

from apps_smoke import expected
from check_elf import check
from desktop_smoke import key, move
from gfx_smoke import ppm
from gpu_performance import FRAME, keypress
from input_latency import EVENT, SUMMARY, distribution
from make_fat16 import make, NOTE_LBA, ORIGINAL
from persistent_smoke import command, NEW_NOTE

MARK = rb"IDLE (WAIT|WAKE) seq=(\d+) counter=(\d+) clock=(\d+) irq=(\d+) waits=(\d+) total_input=(\d+) ctl=([01])\r?\n"
DEADLINE = rb"IDLE DEADLINE elapsed=(\d+) quantum=(\d+) irq=1 ctl=0\r?\n"


def marker(match):
    return dict(zip(("seq","counter","clock","irq","waits","total_input","ctl"),map(int,match.groups()[1:])))


def idle_delta(start,end,hz,tickless):
    assert start["seq"]==end["seq"] and end["counter"]>start["counter"]
    assert start["ctl"]==end["ctl"]==int(not tickless)
    assert start["irq"]==start["waits"]==0 and end["waits"]>=1
    assert end["total_input"]>start["total_input"]
    quantum=hz//10
    elapsed=end["counter"]-start["counter"]
    delta=end["clock"]-start["clock"]
    assert elapsed//quantum<=delta<=(elapsed+quantum-1)//quantum
    if tickless: assert end["irq"]==0
    elif elapsed>=3*quantum: assert end["irq"]>0
    return {"guest_ms":elapsed*1000/hz,"clock_ticks":delta,"timer_irqs":end["irq"],
            "waits":end["waits"],"input_irqs":end["total_input"]-start["total_input"]}


def host_ticks(pid):
    # /proc stat: nombre entre paréntesis puede contener espacios.
    fields=Path(f"/proc/{pid}/stat").read_text().rsplit(") ",1)[1].split()
    return int(fields[11])+int(fields[12])


def session(kernel,memory,backend):
    tickless=backend=="tickless"
    with tempfile.TemporaryDirectory(prefix="nano-idle-") as temp:
        root=Path(temp); image=root/"fat.img"; make(image); original=image.read_bytes()
        sockpath=root/"qmp.sock"
        proc=subprocess.Popen(command(kernel,memory,image,False,sockpath),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,bufsize=0)
        serial=bytearray(); samples=[]; n=0; captures=0
        def read(timeout):
            if select.select([proc.stdout],[],[],timeout)[0]:
                data=os.read(proc.stdout.fileno(),65536)
                if not data: raise RuntimeError("QEMU terminó")
                serial.extend(data)
                if b"BOOT ERROR" in serial or b"FATAL EXCEPTION" in serial: raise RuntimeError("error invitado")
        def until(pattern,off=0):
            deadline=time.monotonic()+15
            while True:
                m=re.search(pattern,serial[off:])
                if m:return m,time.monotonic_ns(),off+m.end()
                if time.monotonic()>deadline or len(serial)>1_000_000:raise RuntimeError(f"{backend} timeout {pattern!r}")
                read(.1)
        def frame(seq,off=0):
            return until(FRAME.replace(rb"frame=(\d+)",rb"frame=("+str(seq).encode()+rb")",1),off)
        def wait_marker(off):
            m,_,end=until(MARK.replace(rb"(WAIT|WAKE)",rb"(WAIT)",1),off)
            return marker(m),end
        def release(code,off):
            pattern=EVENT.replace(rb"kind=(\d+) code=(\d+) value=0x([0-9a-f]+)",rb"kind=(1) code=("+str(code).encode()+rb") value=0x(0+)",1)
            return until(pattern,off)[2]
        try:
            hz=int(until(rb"TIMER: frequency=(\d+) Hz")[0][1])
            until(rb"IDLE: tickless="+(b"1" if tickless else b"0")+rb"\r?\n")
            until(rb"INPUT: irq keyboard=\d+ mouse=\d+")
            n=1;_,_,off=frame(n)
            with socket.socket(socket.AF_UNIX) as sock:
                sock.settimeout(8);sock.connect(str(sockpath))
                with sock.makefile("rwb") as stream:
                    assert "QMP" in json.loads(stream.readline())
                    def execute(name,args=None):
                        obj={"execute":name}
                        if args is not None:obj["arguments"]=args
                        stream.write(json.dumps(obj).encode()+b"\n");stream.flush()
                        while True:
                            line=stream.readline()
                            if not line:raise RuntimeError("QMP cerrado")
                            reply=json.loads(line)
                            if "error" in reply:raise RuntimeError(reply)
                            if "return" in reply:return reply["return"]
                    execute("qmp_capabilities")
                    focus=0;cursor=(4,26);note=ORIGINAL.decode().rstrip();status="F2 SAVE / BACKSPACE"
                    def ref():
                        return expected([note,"",status],["0","","C CLEAR"],
                            ["> WELCOME.TXT","  NOTE.TXT","F5 REFRESH / ENTER"],focus,cursor)
                    def screenshot(wanted):
                        nonlocal captures
                        path=root/"frame.ppm";deadline=time.monotonic()+3
                        while time.monotonic()<deadline:
                            execute("screendump",{"filename":str(path)})
                            if ppm(path)==wanted:
                                captures+=1;return time.monotonic_ns()
                            time.sleep(.002)
                        raise RuntimeError(f"píxeles no coinciden {backend} frame {n}")
                    screenshot(ref())
                    # Primer evento, fuera de medición: el GUI de benchmark
                    # permanece ejecutable al menos dos quanta para preempción.
                    start,off=wait_marker(off)
                    execute("input-send-event",{"events":keypress("tab")})
                    focus=1;n+=1;_,_,frame_end=frame(n,off);screenshot(ref())
                    off=release(15,off);start,off=wait_marker(max(off,frame_end))
                    # Volver al editor con dos TAB separados y confirmar cada frame.
                    for newfocus in (2,0):
                        execute("input-send-event",{"events":keypress("tab")})
                        focus=newfocus;n+=1;_,_,frame_end=frame(n,off);screenshot(ref())
                        off=release(15,off);start,off=wait_marker(max(off,frame_end))
                    def step(label,duration,events,frames,release_code=None,burst=False):
                        nonlocal start,off,n
                        wanted=ref()
                        cpu0=host_ticks(proc.pid);host0=time.monotonic_ns()
                        time.sleep(duration)
                        cpu1=host_ticks(proc.pid);host1=time.monotonic_ns()
                        # Incluso si llegan varias IRQ, el frame tiene otro ID.
                        t0=time.monotonic_ns()
                        execute("input-send-event",{"events":events})
                        w,_,wake_end=until(MARK.replace(rb"(WAIT|WAKE)",rb"(WAKE)",1),off)
                        end=marker(w); row=idle_delta(start,end,hz,tickless)
                        n+=frames;_,t1,frame_end=frame(n,wake_end)
                        t2=screenshot(wanted)
                        row.update(workload=label,requested_idle_ms=duration*1000,
                            host_idle_ms=(host1-host0)/1e6,host_cpu_ms=(cpu1-cpu0)*1000/os.sysconf("SC_CLK_TCK"),
                            host_frame_ms=(t1-t0)/1e6,host_pixels_ms=(t2-t0)/1e6,start=start,end=end)
                        samples.append(row)
                        if burst:
                            # El último TAB puede haber sido consumido antes de
                            # frame(n); identificar las seis transiciones, no la primera.
                            pattern=EVENT.replace(rb"kind=(\d+) code=(\d+) value=0x([0-9a-f]+)",rb"kind=(1) code=(15) value=0x([0-9a-f]+)",1)
                            p=off
                            values=[]
                            for _ in range(6):
                                m,_,p=until(pattern,p);values.append(int(m[4],16))
                            assert values==[1,0]*3
                            frame_end=max(frame_end,p)
                        elif release_code is not None:
                            frame_end=max(frame_end,release(release_code,off))
                        start,off=wait_marker(frame_end)
                    note=note[:-1];step("edit",.35,keypress("backspace"),1,14)
                    note+="X";step("edit",.65,keypress("x"),1,45)
                    status="SAVED NOTE.TXT";step("save",1.05,keypress("f2"),1,60)
                    focus=1;step("focus",1.75,keypress("tab"),1,15)
                    cursor=(254,196);step("mouse",.35,move(250,170),1)
                    step("burst",.65,keypress("tab")*3,3,burst=True)
                    execute("input-send-event",{"events":key("esc",True)})
            until(rb"NANO_PERSIST_TIMER_OK")
            assert [int(f[1]) for f in re.finditer(FRAME,serial)]==list(range(1,n+1))
            p=until(rb"APPS: private_restored=\d+ messages=\d+ blocked=\d+ switches=\d+ preemptions=(\d+) denied=\d+ bad_ptr=\d+ faults=0 files=4")[0]
            assert int(p[1])>=2, "falta preempción EL0 tras reposo"
            summary=dict(zip(("keyboard_irq","mouse_irq","empty_irq","polls","waits","timer_only","events"),map(int,until(SUMMARY)[0].groups())))
            assert summary["keyboard_irq"]>0 and summary["mouse_irq"]>0
            if tickless: assert summary["timer_only"]==0
            initial=until(rb"PERSIST: initial=(\d+) ro=0")[0]
            restored=until(rb"PERSIST: restored=(\d+) reads=(\d+) writes=1 flushes=1")[0]
            assert initial[1]==restored[1]
            private=until(rb"APPS: contexts=4 private_pages=(\d+) mailbox=\d+ free=(\d+)")[0]
            assert int(private[1])==25 and int(initial[1])-int(private[2])==104
            desired=bytearray(original);desired[NOTE_LBA*512:NOTE_LBA*512+16]=NEW_NOTE
            assert image.read_bytes()==desired
            deadline=None
            if tickless:
                m=until(DEADLINE)[0]; elapsed,quantum=map(int,m.groups())
                assert elapsed>=quantum==hz//10
                deadline={"elapsed_ms":elapsed*1000/hz,"quantum_ms":quantum*1000/hz}
            return {"samples":samples,"frequency":hz,"host_tick_hz":os.sysconf("SC_CLK_TCK"),"captures":captures,
                    "frames":n,"free_restored":int(restored[1]),"dynamic_pages":104,"preemptions":int(p[1]),
                    "summary":summary,"deadline":deadline}
        except Exception:
            print(serial.decode(errors="replace"),flush=True);raise
        finally:
            proc.terminate()
            try:proc.wait(timeout=3)
            except subprocess.TimeoutExpired:proc.kill();proc.wait()


def compare(a,b):
    assert len(a["samples"])==len(b["samples"])==6
    assert a["frames"]==b["frames"] and a["captures"]==b["captures"]
    assert a["summary"]["events"]==b["summary"]["events"]
    assert sum(r["timer_irqs"] for r in a["samples"])>0
    assert all(r["timer_irqs"]==0 for r in b["samples"])
    assert b["deadline"] is not None


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--periodic",required=True);p.add_argument("--tickless",required=True)
    p.add_argument("--memory",type=int,nargs="+",default=[8,32,64]);p.add_argument("--label",default="ReleaseSmall")
    a=p.parse_args()
    for kernel in (a.periodic,a.tickless):check(Path(kernel).read_bytes())
    print("IDLE BENCH ENV",a.label,subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0],flush=True)
    for i,memory in enumerate(a.memory):
        order=(("periodic",a.periodic),("tickless",a.tickless))
        if i%2:order=order[::-1]
        data={}
        for backend,kernel in order:
            data[backend]=session(kernel,memory,backend)
            print("IDLE BENCH",a.label,memory,backend,json.dumps(data[backend],separators=(",",":")),flush=True)
        compare(data["periodic"],data["tickless"])
    print("IDLE BENCH OK",a.label,flush=True)


if __name__=="__main__":main()
