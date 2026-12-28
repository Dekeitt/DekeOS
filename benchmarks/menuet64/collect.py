"""Read user-exported data only. Do not fetch, modify, or redistribute Menuet64."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from nanobench import distribution
CHECKSUM=8189327137530073953

def parse(raw):
    if len(raw)!=24+11*16: raise ValueError("invalid report length")
    magic,count,cpl=struct.unpack_from("<8sQQ",raw)
    if (magic,count,cpl)!=(b"NBM64V1\0",11,3): raise ValueError("invalid report identity or privilege")
    pairs=list(struct.iter_unpack("<QQ",raw[24:]))
    if any(t<=0 or c!=CHECKSUM for t,c in pairs): raise ValueError("invalid timestamp or checksum")
    return dict(cpl=cpl,warmup_ticks=pairs[0][0],ticks=[t for t,_ in pairs[1:]],checksum=CHECKSUM)

def collect(paths,metadata):
    if len(paths)<5 or len({p.resolve() for p in paths})!=len(paths): raise ValueError("need five distinct boot reports")
    fields=("version","original_image_sha256","application_sha256","machine","cpu","clock_model","qemu_version","boot_ids")
    if any(k not in metadata for k in fields): raise ValueError("missing provenance")
    for k in ("original_image_sha256","application_sha256"):
        if not re.fullmatch(r"[a-f0-9]{64}",metadata[k]): raise ValueError("invalid hash")
    if metadata["clock_model"] not in ("tcg-wall","tcg-icount","physical-tsc"): raise ValueError("unknown clock")
    if len(metadata["boot_ids"])!=len(paths) or len(set(metadata["boot_ids"]))!=len(paths): raise ValueError("boot IDs must be unique")
    boots=[dict(id=i,report_sha256=hashlib.sha256(p.read_bytes()).hexdigest(),**parse(p.read_bytes())) for p,i in zip(paths,metadata["boot_ids"])]
    return dict(schema=1,workload="x86_64-lcg-100000-v1",system="Menuet64",provenance=metadata,boots=boots,metrics_ticks=distribution([t for b in boots for t in b["ticks"]]),
        limitations="User-attested independent boots and original image hash; no OS image included. CPL proof supplied by application. Not comparable to other clock models or platform profiles.")

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("--metadata",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("reports",type=Path,nargs="+")
    a=p.parse_args()
    a.output.write_text(json.dumps(collect(a.reports,json.loads(a.metadata.read_text())),indent=2,allow_nan=False)+"\n")
