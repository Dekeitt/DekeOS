"""Compare the shared ARM64 workload, not isolated kernel overhead."""
import argparse
import json
from pathlib import Path
from nanobench import distribution

def compare(bare, nano):
    expected=1
    for _ in range(100000):
        expected=(expected*6364136223846793005+1)&((1<<64)-1)
    results={}
    for report,system in ((bare,"baremetal-arm64"),(nano,"NanoOS-EL0")):
        if report["system"]!=system or report["iterations"]!=100000 or report["checksum"]!=expected:
            raise ValueError("workload identity mismatch")
        freq=report["frequency"]
        ticks=report["samples_ticks"]
        if type(freq)!=int or freq<=0 or len(ticks)!=10 or any(type(t)!=int or t<=0 for t in ticks):
            raise ValueError("invalid counter samples")
        results[system]=distribution([t*1e6/freq for t in ticks])
    if bare["frequency"]!=nano["frequency"]:
        raise ValueError("different counter frequency")
    a=results["baremetal-arm64"]["median"]
    b=results["NanoOS-EL0"]["median"]
    return dict(schema=1,workload="arm64-lcg-100000-v1",unit="us",results=results,
                nano_to_bare_time_ratio=b/a,relative_throughput=a/b,
                comparable_scope="compute only; MMU/cache/IRQ configurations differ",
                frequency=bare["frequency"],checksum=expected)

def main():
    p=argparse.ArgumentParser()
    p.add_argument("bare",type=Path)
    p.add_argument("nano",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    result=compare(json.loads(a.bare.read_text()),json.loads(a.nano.read_text()))
    a.output.write_text(json.dumps(result,indent=2,allow_nan=False)+"\n")
    print("NanoBench ARM64 compute: NanoOS/bare median time ratio = %.4f" % result["nano_to_bare_time_ratio"])
    print("Compute only; not isolated OS overhead or physical CPU cycles.")

if __name__=="__main__": main()
