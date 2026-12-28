"""Run standalone AArch64 compute reference; validate every result."""
import json
import subprocess
import sys
import time
import selectors
from collections import deque
from syscall_protocol import sample as svc_sample, report as svc_report

def main():
    expected=1
    for _ in range(100000):
        expected=(expected*6364136223846793005+1)&((1<<64)-1)
    mode=sys.argv[2] if len(sys.argv)>2 else "bare"
    if mode not in ("bare","bare-mmu","nano","nano-syscall","zephyr","freertos","threadx"): raise ValueError("unknown system")
    # Zephyr v4.1.0 board DTS describes 128 MiB and GICv3. Do not boot
    # a GICv3 guest against NanoOS's GICv2 machine.
    gic=3 if mode=="zephyr" else 2
    memory=128 if mode=="zephyr" else 32
    machine=f"virt-8.2,virtualization=off,secure=off,gic-version={gic}"
    cmd=["qemu-system-aarch64","-machine",machine,"-cpu","cortex-a53","-accel","tcg","-smp","1","-m",f"{memory}M","-nic","none","-no-reboot","-display","none","-monitor","none","-serial","stdio","-kernel",sys.argv[1]]
    accel="tcg"; cpu="cortex-a53"
    if len(sys.argv)>3:
        if sys.argv[3:]!=["--kvm"] or mode not in ("bare","bare-mmu","nano"): raise ValueError("unsupported accelerator profile")
        sys.path.insert(0,str(__import__("pathlib").Path(__file__).resolve().parents[1]))
        from hardware_arm64 import host_identity
        host_identity()
        accel="kvm"; cpu="host"
        cmd[cmd.index("-accel")+1]=accel
        cmd[cmd.index("-cpu")+1]=cpu
    syscalls=mode=="nano-syscall"
    nano=mode in ("nano","nano-syscall")
    p=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    sent=False
    tail=deque(maxlen=32)
    svc_samples={}; compute_done=False
    samples=[]; freq=None; buf=b""; done=False; state=None; rtos=None
    try:
        with selectors.DefaultSelector() as sel:
            sel.register(p.stdout,selectors.EVENT_READ)
            deadline=time.monotonic()+(30 if syscalls else 15)
            while not done and time.monotonic()<deadline:
                if not sel.select(max(0,deadline-time.monotonic())): break
                chunk=p.stdout.read1(4096)
                if not chunk: break
                buf+=chunk
                if len(buf)>65536: raise ValueError("serial overflow")
                if nano and not sent and b"nano> " in buf:
                    p.stdin.write(b"run demo\r"); p.stdin.flush(); sent=True
                while b"\n" in buf:
                    line,buf=buf.split(b"\n",1)
                    line=line.strip()
                    tail.append(line.decode("utf-8",errors="replace")[:512])
                    if line.startswith(b"NB FREQ "): freq=int(line.split()[2])
                    elif line.startswith(b"NB RTOS FAIL"): raise ValueError("RTOS assertion")
                    elif line.startswith(b"NB RTOS READY "):
                        if rtos is not None: raise ValueError("duplicate RTOS proof")
                        ticks,peer,el,sctlr=map(int,line.split()[3:])
                        if ticks<2 or peer<1 or el!=4 or sctlr&0x1005:
                            raise ValueError("invalid RTOS scheduler proof")
                        rtos=dict(timer_ticks=ticks,peer_runs=peer,current_el=el,sctlr=sctlr)
                    elif line.startswith(b"NB STATE "):
                        if state is not None: raise ValueError("duplicate state")
                        vals=list(map(int,line.split()[2:]))
                        if len(vals)!=5: raise ValueError("invalid state")
                        state=dict(zip(("sctlr","tcr","mair","daif","current_el"),vals))
                    elif line.startswith(b"NB SAMPLE "):
                        _,_,ticks,result=line.split()
                        if int(result)!=expected: raise ValueError("checksum")
                        samples.append(int(ticks))
                    elif line==b"NB DONE":
                        compute_done=True
                        if not syscalls: done=True
                    elif syscalls and line==b"NB SVC BAD":
                        raise ValueError("guest ABI result mismatch")
                    elif syscalls and line==b"NB SVC DONE":
                        done=True
                    elif syscalls and line.startswith(b"NB SVC "):
                        if not compute_done: raise ValueError("unexpected syscall sample")
                        svc_sample(line.decode("ascii"),svc_samples)
        if not done or not compute_done or not freq or len(samples)!=11 or min(samples)<=0: raise ValueError("incomplete benchmark")
        if syscalls:
            print(json.dumps(svc_report(svc_samples,freq)))
            return
        if mode in ("freertos","threadx") and rtos is None: raise ValueError("missing RTOS scheduler proof")
        if mode=="bare-mmu":
            if state is None or state["sctlr"] & 0x81005 != 0x81005 or state["tcr"] != 0xb5993519 or state["mair"] != 0xff00 or state["daif"] & 0x3c0 != 0x3c0 or state["current_el"] != 4:
                raise ValueError("MMU reference state mismatch")
        print(json.dumps(dict(state=state,rtos=rtos,machine=machine,memory_mib=memory,cpu=cpu,accel=accel,system={"nano":"NanoOS-EL0","bare":"baremetal-arm64","bare-mmu":"baremetal-arm64-mmu","zephyr":"Zephyr","freertos":"FreeRTOS","threadx":"ThreadX"}[mode],frequency=freq,warmup=samples[0],samples_ticks=samples[1:],samples_us=[x*1e6/freq for x in samples[1:]],checksum=expected,iterations=100000)))
    except Exception:
        print("Last guest serial lines:",*tail,buf.decode("utf-8",errors="replace")[-512:],sep="\n",file=sys.stderr)
        raise
    finally:
        if p.poll() is None: p.kill()
        p.wait()

if __name__=="__main__": main()
