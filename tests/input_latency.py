"""A/B de entrada en QEMU TCG: reloj invitado y observaciones host separados."""
import argparse
import json
import math
import os
from pathlib import Path
import random
import re
import select
import socket
import statistics
import subprocess
import tempfile
import time

from apps_smoke import expected
from check_elf import check
from desktop_smoke import key, move
from gfx_smoke import ppm
from make_fat16 import make, ORIGINAL
from persistent_smoke import command

EVENT = rb"INPUT EVENT seq=(\d+) kind=(\d+) code=(\d+) value=0x([0-9a-f]+) counter=(\d+) irq=(\d+) irq_counter=(\d+)\r?\n"
SUMMARY = rb"INPUT: summary keyboard_irq=(\d+) mouse_irq=(\d+) empty_irq=(\d+) polls=(\d+) waits=(\d+) timer_only=(\d+) events=(\d+)\r?\n"


def distribution(values):
    ordered = sorted(values)
    if not ordered or any(not math.isfinite(x) or x < 0 for x in ordered):
        raise ValueError("muestras inválidas")
    return {"n": len(ordered), "median": round(statistics.median(ordered),3),
            "p95": round(ordered[math.ceil(0.95*len(ordered))-1],3),
            "max": round(ordered[-1],3), "samples": [round(x,3) for x in values]}


def session(kernel, memory, mode, samples, seed):
    """Cada estímulo se confirma por secuencia, frame y píxeles exactos."""
    with tempfile.TemporaryDirectory(prefix="nano-input-") as temp:
        work=Path(temp)
        image=work/"fat.img"
        make(image)
        original=image.read_bytes()
        sockpath=work/"qmp.sock"
        proc=subprocess.Popen(command(kernel,memory,image,True,sockpath), stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,bufsize=0)
        serial=bytearray()
        def until(pattern, offset=0):
            deadline=time.monotonic()+15
            while True:
                match=re.search(pattern,serial[offset:])
                if match: return match,time.monotonic_ns()
                if time.monotonic()>deadline or len(serial)>1_000_000:
                    raise RuntimeError(f"{mode} timeout: {pattern!r}")
                if select.select([proc.stdout],[],[],0.1)[0]:
                    data=os.read(proc.stdout.fileno(),65536)
                    if not data: raise RuntimeError("QEMU terminó")
                    serial.extend(data)
                    if b"BOOT ERROR" in serial or b"FATAL EXCEPTION" in serial:
                        raise RuntimeError("error del invitado")
        def frame(n):
            return until(rb"APPS: frame="+str(n).encode()+rb" rect=[^\n]+\n")
        result={kind:{metric:[] for metric in ("host_event_ms","host_frame_ms","host_pixels_ms","guest_present_ms", "irq_to_dequeue_ms")} for kind in ("keyboard","mouse")}
        try:
            frequency=int(until(rb"TIMER: frequency=(\d+) Hz")[0][1])
            until(rb"INPUT: irq keyboard=\d+ mouse=\d+" if mode=="irq" else rb"INPUT: poll\r?\n")
            frame(1)
            with socket.socket(socket.AF_UNIX) as sock:
                sock.settimeout(8); sock.connect(str(sockpath))
                with sock.makefile("rwb") as stream:
                    assert "QMP" in json.loads(stream.readline())
                    def execute(name,args=None):
                        obj={"execute":name}
                        if args is not None: obj["arguments"]=args
                        stream.write(json.dumps(obj).encode()+b"\n"); stream.flush()
                        while True:
                            line=stream.readline()
                            if not line: raise RuntimeError("QMP cerrado")
                            reply=json.loads(line)
                            if "error" in reply: raise RuntimeError(reply)
                            if "return" in reply: return reply["return"]
                    execute("qmp_capabilities")
                    focus=0; cursor=(4,26); n=1
                    def screenshot(wanted):
                        path=work/"frame.ppm"
                        deadline=time.monotonic()+3
                        while time.monotonic()<deadline:
                            execute("screendump",{"filename":str(path)})
                            if ppm(path)==wanted: return time.monotonic_ns()
                            time.sleep(.002)
                        raise RuntimeError("píxeles no coinciden")
                    def reference():
                        return expected([ORIGINAL.decode().rstrip(),"","F2 SAVE / BACKSPACE"], ["0","","C CLEAR"],
                                        ["> WELCOME.TXT","  NOTE.TXT","F5 REFRESH / ENTER"],focus,cursor)
                    screenshot(reference())
                    # Reposo fijo, luego eventos a fases de reloj variadas y reproducibles.
                    time.sleep(.65)
                    rng=random.Random(seed)
                    seen_irq=[0,0]
                    for i in range(samples):
                        for kind in ("keyboard","mouse"):
                            want_kind,want_code,want_value=(1,15,1) if kind=="keyboard" else (0,0,0)
                            if kind=="keyboard":
                                events=key("tab",True)+key("tab",False)
                                focus=(focus+1)%3
                            else:
                                dx=2 if i%2==0 else -2
                                events=move(dx,0)
                                cursor=(cursor[0]+dx,cursor[1])
                            wanted=reference() # no cargar el tiempo medido con oráculo Python
                            time.sleep(rng.uniform(.012,.115))
                            offset=len(serial)
                            t0=time.monotonic_ns()
                            execute("input-send-event",{"events":events})
                            # Mouse: SYN_REPORT es el evento que provoca repintado.
                            pattern=(rb"INPUT EVENT seq=(\d+) kind="+str(want_kind).encode()+rb" code="+str(want_code).encode()+
                                     rb" value=0x0*"+str(want_value).encode()+rb" counter=(\d+) irq=(\d+) irq_counter=(\d+)\r?\n")
                            m,t1=until(pattern,offset)
                            seq,receipt,generation,irq_timestamp=map(int,m.groups())
                            p,_=until(rb"INPUT PRESENT seq="+str(seq).encode()+rb" ticks=(\d+)\r?\n",offset)
                            n+=1
                            _,t2=frame(n)
                            t3=screenshot(wanted)
                            metrics=result[kind]
                            metrics["host_event_ms"].append((t1-t0)/1e6)
                            metrics["host_frame_ms"].append((t2-t0)/1e6)
                            metrics["host_pixels_ms"].append((t3-t0)/1e6)
                            metrics["guest_present_ms"].append(int(p[1])*1000/frequency)
                            # Proxy, no latencia de hardware: último IRQ del puerto
                            # previo a desencolar, solo una generación nueva por muestra.
                            j=int(kind=="mouse")
                            if mode=="irq" and generation>seen_irq[j] and 0<irq_timestamp<=receipt:
                                metrics["irq_to_dequeue_ms"].append((receipt-irq_timestamp)*1000/frequency)
                            seen_irq[j]=generation
                    # Ráfaga en una sola petición QMP: seis transiciones, 3 frames,
                    # orden down/up y conservación exacta del estado tras un ciclo.
                    offset=len(serial)
                    execute("input-send-event",{"events":(key("tab",True)+key("tab",False))*3})
                    n+=3; frame(n); screenshot(reference())
                    # Exigir las seis transiciones y no solo el último frame.
                    wanted=rb"INPUT EVENT seq=\d+ kind=1 code=15 value=0x0*([01]) counter=\d+ irq=\d+ irq_counter=\d+\r?\n"
                    deadline=time.monotonic()+5
                    while len(re.findall(wanted,serial[offset:]))<6 and time.monotonic()<deadline:
                        if select.select([proc.stdout],[],[],.1)[0]: serial.extend(os.read(proc.stdout.fileno(),65536))
                    assert re.findall(wanted,serial[offset:])==[b"1",b"0"]*3
                    execute("input-send-event",{"events":key("esc",True)})
            until(rb"NANO_PERSIST_TIMER_OK")
            s=until(SUMMARY)[0]
            counts=dict(zip(("keyboard_irq","mouse_irq","empty_irq","polls","waits","timer_only","events"),map(int,s.groups())))
            assert counts["events"]>=samples*4+7
            if mode=="irq":
                assert counts["keyboard_irq"]>0 and counts["mouse_irq"]>0 and counts["timer_only"]>=3
            else:
                assert counts["keyboard_irq"]==counts["mouse_irq"]==counts["timer_only"]==0
            restored=until(rb"PERSIST: restored=(\d+) reads=(\d+) writes=0 flushes=0")[0]
            initial=until(rb"PERSIST: initial=(\d+) ro=1")[0]
            assert restored[1]==initial[1]
            assert image.read_bytes()==original
            for kind,metrics in result.items():
                for name,values in list(metrics.items()):
                    if name=="irq_to_dequeue_ms" and not values: metrics[name]=None
                    else: metrics[name]=distribution(values)
            return {"metrics":result,"counts":counts,"free_restored":int(restored[1]),"frames":n,"frequency":frequency}
        except Exception:
            print(serial.decode(errors="replace"),flush=True)
            raise
        finally:
            proc.terminate()
            try: proc.wait(timeout=3)
            except subprocess.TimeoutExpired: proc.kill(); proc.wait()


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--poll",required=True); p.add_argument("--irq",required=True)
    p.add_argument("--memory",type=int,nargs="+",default=[8,32,64]); p.add_argument("--samples",type=int,default=16)
    p.add_argument("--label",default="ReleaseSmall")
    a=p.parse_args()
    if a.samples<4: p.error("al menos cuatro muestras por dispositivo")
    for kernel in (a.poll,a.irq): check(Path(kernel).read_bytes())
    print("INPUT BENCH ENV",a.label,subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0],flush=True)
    for j,memory in enumerate(a.memory):
        # Alternar orden por configuración para reducir sesgo de calentamiento.
        for mode,kernel in ((("poll",a.poll),("irq",a.irq)) if j%2==0 else (("irq",a.irq),("poll",a.poll))):
            res=session(kernel,memory,mode,a.samples,1234+memory)
            print("INPUT BENCH",a.label,memory,mode,json.dumps(res,separators=(",",":")),flush=True)


if __name__=="__main__": main()
