"""Run standalone AArch64 compute reference; validate every result."""
import json
import subprocess
import sys
import time
import selectors

def main():
    expected=1
    for _ in range(100000):
        expected=(expected*6364136223846793005+1)&((1<<64)-1)
    cmd=["qemu-system-aarch64","-machine","virt-8.2,virtualization=off,secure=off,gic-version=2","-cpu","cortex-a53","-accel","tcg","-smp","1","-m","32M","-nic","none","-no-reboot","-display","none","-monitor","none","-serial","stdio","-kernel",sys.argv[1]]
    mode=sys.argv[2] if len(sys.argv)>2 else "bare"
    if mode not in ("bare","bare-mmu","nano","zephyr"): raise ValueError("unknown system")
    nano=mode=="nano"
    p=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    sent=False
    samples=[]; freq=None; buf=b""; done=False; state=None
    try:
        with selectors.DefaultSelector() as sel:
            sel.register(p.stdout,selectors.EVENT_READ)
            deadline=time.monotonic()+15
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
                    if line.startswith(b"NB FREQ "): freq=int(line.split()[2])
                    elif line.startswith(b"NB STATE "):
                        if state is not None: raise ValueError("duplicate state")
                        vals=list(map(int,line.split()[2:]))
                        if len(vals)!=5: raise ValueError("invalid state")
                        state=dict(zip(("sctlr","tcr","mair","daif","current_el"),vals))
                    elif line.startswith(b"NB SAMPLE "):
                        _,_,ticks,result=line.split()
                        if int(result)!=expected: raise ValueError("checksum")
                        samples.append(int(ticks))
                    elif line==b"NB DONE": done=True
        if not done or not freq or len(samples)!=11 or min(samples)<=0: raise ValueError("incomplete benchmark")
        if mode=="bare-mmu":
            if state is None or state["sctlr"] & 0x81005 != 0x81005 or state["tcr"] != 0xb5993519 or state["mair"] != 0xff00 or state["daif"] & 0x3c0 != 0x3c0 or state["current_el"] != 4:
                raise ValueError("MMU reference state mismatch")
        print(json.dumps(dict(state=state,system={"nano":"NanoOS-EL0","bare":"baremetal-arm64","bare-mmu":"baremetal-arm64-mmu","zephyr":"Zephyr"}[mode],frequency=freq,warmup=samples[0],samples_ticks=samples[1:],samples_us=[x*1e6/freq for x in samples[1:]],checksum=expected,iterations=100000)))
    finally:
        if p.poll() is None: p.kill()
        p.wait()

if __name__=="__main__": main()
