"""A/B de daño gráfico, raster, transferencias y flush; QEMU TCG, disco RO."""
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
from gfx_smoke import WIDTH, HEIGHT, ppm
from input_latency import distribution
from make_fat16 import make, ORIGINAL
from persistent_smoke import command, process_cpu_ticks

GPU = rb"GPU FRAME seq=(\d+) batches=(\d+) draws=(\d+) fill_pixels=(\d+) raster_ticks=(\d+) transfer_ticks=(\d+) flush_ticks=(\d+) commands=(\d+) bytes=(\d+) flush_pixels=(\d+) regions=([0-9,;]+)\r?\n"
FRAME = rb"APPS: frame=(\d+) rect=(\d+),(\d+),(\d+),(\d+) bytes=(\d+)\r?\n"


def strips(regions):
    """Transferencias: una por franja de 24 filas."""
    return sum((r[3]+23)//24 for r in regions)


def parse_metrics(gpu, frame, hz):
    fields=list(map(int,gpu.groups()[:10]))
    seq,batches,draws,pixels,raster,transfer,flush,commands,size,flushed=fields
    regions=[tuple(map(int,r.split(b","))) for r in gpu[11].split(b";")]
    nr,x,y,w,h,reported=map(int,frame.groups())
    assert seq==nr and batches>0 and batches<=draws<=16*batches and pixels>0
    # Todas las franjas y un único FLUSH.
    assert len(regions) in (1,2) and commands==strips(regions)+1
    assert all(0<=a<WIDTH and 0<=b<HEIGHT and 0<c<=WIDTH-a and 0<d<=HEIGHT-b for a,b,c,d in regions)
    if len(regions)==2:
        a,b,c,d=regions[0]; e,f,g,k=regions[1]
        assert min(a+c,e+g)<=max(a,e) or min(b+d,f+k)<=max(b,f), "regiones solapadas"
    bounds=(min(r[0] for r in regions),min(r[1] for r in regions),max(r[0]+r[2] for r in regions),max(r[1]+r[3] for r in regions))
    assert bounds==(x,y,x+w,y+h)
    assert size==reported==4*sum(r[2]*r[3] for r in regions) and flushed==w*h
    return {"seq":seq,"batches":batches,"draws":draws,"fill_pixels":pixels,"raster_ms":raster*1000/hz,
            "transfer_ms":transfer*1000/hz,"flush_ms":flush*1000/hz,"commands":commands,"bytes":size,
            "flush_pixels":flushed,"regions":regions}


def keypress(name):
    return key(name,True)+key(name,False)


def session(kernel,memory,backend,measure=False):
    with tempfile.TemporaryDirectory(prefix="nano-gpu-") as temp:
        root=Path(temp); image=root/"fat.img"; make(image); original=image.read_bytes()
        sockpath=root/"qmp.sock"
        host_begin=time.monotonic_ns()
        proc=subprocess.Popen(command(kernel,memory,image,True,sockpath),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,bufsize=0)
        serial=bytearray(); frames=[]; captures=0; n=0
        def read(timeout):
            if select.select([proc.stdout],[],[],timeout)[0]:
                chunk=os.read(proc.stdout.fileno(),65536)
                if not chunk: raise RuntimeError("QEMU terminó")
                serial.extend(chunk)
                if b"BOOT ERROR" in serial or b"FATAL EXCEPTION" in serial: raise RuntimeError("error invitado")
        def until(pattern, offset=0):
            deadline=time.monotonic()+15
            while True:
                m=re.search(pattern,serial[offset:])
                if m: return m,time.monotonic_ns()
                if time.monotonic()>deadline or len(serial)>1_000_000: raise RuntimeError(f"{backend} timeout {pattern!r}")
                read(.1)
        def frame(seq, label, t0=None, offset=0):
            # Instrumentación GPU precede marcador APPS; cada frame tiene un ID.
            f,t=until(FRAME,offset)
            if int(f[1])!=seq:
                pattern=FRAME.replace(rb"frame=(\d+)",rb"frame=("+str(seq).encode()+rb")",1)
                f,t=until(pattern,offset)
            g,_=until(GPU.replace(rb"seq=(\d+)",rb"seq=("+str(seq).encode()+rb")",1),offset)
            row=parse_metrics(g,f,frequency); row["workload"]=label
            if t0 is not None: row["host_frame_ms"]=(t-t0)/1e6
            frames.append(row)
            return row
        try:
            cpu_begin=process_cpu_ticks(proc.pid) if measure else 0
            frequency=int(until(rb"TIMER: frequency=(\d+) Hz")[0][1])
            until(rb"INPUT: irq keyboard=\d+ mouse=\d+")
            until(rb"GPU: optimized="+(b"1" if backend=="precise" else b"0")+rb"\r?\n")
            n=1; frame(n,"initial")
            with socket.socket(socket.AF_UNIX) as sock:
                sock.settimeout(8);sock.connect(str(sockpath))
                with sock.makefile("rwb") as stream:
                    assert "QMP" in json.loads(stream.readline())
                    def execute(name,args=None):
                        obj={"execute":name}
                        if args is not None: obj["arguments"]=args
                        stream.write(json.dumps(obj).encode()+b"\n");stream.flush()
                        while True:
                            line=stream.readline()
                            if not line: raise RuntimeError("QMP cerrado")
                            reply=json.loads(line)
                            if "error" in reply: raise RuntimeError(reply)
                            if "return" in reply: return reply["return"]
                    execute("qmp_capabilities")
                    focus=0;cursor=(4,26);note=ORIGINAL.decode().rstrip()
                    def ref():
                        return expected([note,"","F2 SAVE / BACKSPACE"],["0","","C CLEAR"],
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
                    def step(label,events):
                        nonlocal n
                        wanted=ref();off=len(serial);t0=time.monotonic_ns()
                        execute("input-send-event",{"events":events});n+=1
                        row=frame(n,label,t0,off)
                        row["host_pixels_ms"]=(screenshot(wanted)-t0)/1e6
                    screenshot(ref())
                    for _ in range(8):
                        note=note[:-1];step("edit",keypress("backspace"))
                        note+="E";step("edit",keypress("e"))
                    for _ in range(9):
                        focus=(focus+1)%3;step("focus",keypress("tab"))
                    for i in range(8):
                        dx=2 if i%2==0 else -2;cursor=(cursor[0]+dx,cursor[1]);step("near",move(dx,0))
                    for i in range(6):
                        dx,dy=(250,170) if i%2==0 else (-250,-170)
                        cursor=(cursor[0]+dx,cursor[1]+dy);step("far",move(dx,dy))
                    # Recorte extremo, y movimiento saturado: B no genera frame.
                    cursor=(319,239);step("edge",move(1000,1000))
                    off=len(serial);t0=time.monotonic_ns();execute("input-send-event",{"events":move(5,5)})
                    # El contador de entrada confirma SYN_REPORT procesado; no basta con dormir.
                    until(rb"INPUT EVENT seq=\d+ kind=0 code=0 value=0x0+ counter=\d+ irq=\d+ irq_counter=\d+\r?\n",off)
                    if backend=="union": n+=1;frame(n,"clamped",t0,off)
                    else:
                        end=time.monotonic()+.12
                        while time.monotonic()<end: read(.01)
                        assert re.search(FRAME,serial[off:]) is None
                    screenshot(ref())
                    cursor=(4,26);step("edge",move(-315,-213))
                    # Ráfaga ordenada ya verificada por H18; comprobar frames y píxel final.
                    off=len(serial);execute("input-send-event",{"events":keypress("tab")*3})
                    for _ in range(3): n+=1;frame(n,"burst",offset=off)
                    screenshot(ref())
                    execute("input-send-event",{"events":key("esc",True)})
            until(rb"NANO_PERSIST_TIMER_OK")
            assert [int(m[1]) for m in re.finditer(FRAME,serial)]==list(range(1,n+1))
            assert [int(m[1]) for m in re.finditer(GPU,serial)]==list(range(1,n+1))
            initial=until(rb"PERSIST: initial=(\d+) ro=1")[0]
            restored=until(rb"PERSIST: restored=(\d+) reads=(\d+) writes=0 flushes=0")[0]
            assert initial[1]==restored[1] and image.read_bytes()==original
            private=until(rb"APPS: contexts=4 private_pages=(\d+) mailbox=\d+ free=(\d+)")[0]
            pages=25
            assert int(private[1])==pages and int(initial[1])-int(private[2])==pages+12
            summary=until(rb"INPUT: summary keyboard_irq=(\d+) mouse_irq=(\d+) empty_irq=(\d+)")[0]
            assert int(summary[1])>0 and int(summary[2])>0
            result={"samples":frames,"captures":captures,"free_restored":int(restored[1]),"dynamic_pages":pages+12,"frequency":frequency}
            if measure:
                result.update(serial=bytes(serial),host_ms=(time.monotonic_ns()-host_begin)/1e6,
                              host_cpu_ms=(process_cpu_ticks(proc.pid)-cpu_begin)*1000/os.sysconf("SC_CLK_TCK"),
                              host_tick_hz=os.sysconf("SC_CLK_TCK"))
            return result
        except Exception:
            print(serial.decode(errors="replace"),flush=True);raise
        finally:
            proc.terminate()
            try: proc.wait(timeout=3)
            except subprocess.TimeoutExpired: proc.kill();proc.wait()


def summarize(data):
    result={}
    for label in sorted({r["workload"] for r in data["samples"]}):
        rows=[r for r in data["samples"] if r["workload"]==label]
        metrics={k:distribution([r[k] for r in rows]) for k in ("bytes","flush_pixels","fill_pixels","draws","batches","commands","raster_ms","transfer_ms","flush_ms","host_frame_ms","host_pixels_ms") if all(k in r for r in rows)}
        for k in metrics: metrics[k].pop("samples")
        result[label]={"frames":len(rows),"split_frames":sum(len(r["regions"])==2 for r in rows),"metrics":metrics}
    return result


def compare(a,b):
    a,b=summarize(a),summarize(b)
    for k in ("edit","focus","far"):
        assert a[k]["frames"]==b[k]["frames"]
        for metric in ("bytes","fill_pixels"):
            assert b[k]["metrics"][metric]["median"]<a[k]["metrics"][metric]["median"],(k,metric,a[k],b[k])
    assert b["far"]["split_frames"]==6 and a["far"]["split_frames"]==0
    assert "clamped" in a and "clamped" not in b


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--union",required=True);p.add_argument("--precise",required=True)
    p.add_argument("--memory",type=int,nargs="+",default=[8,32,64]);p.add_argument("--label",default="ReleaseSmall")
    args=p.parse_args()
    for kernel in (args.union,args.precise):check(Path(kernel).read_bytes())
    print("GPU BENCH ENV",args.label,subprocess.check_output(["qemu-system-aarch64","--version"],text=True).splitlines()[0],flush=True)
    for i,memory in enumerate(args.memory):
        result={}
        order=(("union",args.union),("precise",args.precise))
        if i%2:order=order[::-1]
        for backend,kernel in order:
            data=session(kernel,memory,backend);result[backend]=data
            print("GPU BENCH",args.label,memory,backend,json.dumps(data,separators=(",",":")),flush=True)
            print("GPU SUMMARY",args.label,memory,backend,json.dumps(summarize(data),separators=(",",":")),flush=True)
        compare(result["union"],result["precise"])
    print("GPU BENCH OK",args.label,flush=True)


if __name__=="__main__": main()
