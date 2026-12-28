"""Construct only a regular raw test image; never write a host disk."""
from pathlib import Path
import argparse

def image(boot,loader,kernel,payload,output):
    parts=[p.read_bytes() for p in (boot,loader,kernel,payload)]
    if len(parts[0])!=512 or parts[0][-2:]!=b"\x55\xaa": raise ValueError("invalid BIOS MBR")
    if len(parts[1])!=4096 or len(parts[2])!=20480 or not parts[3][:8].strip(b"\0"):
        raise ValueError("unexpected upstream layout or empty payload")
    software=b"".join(parts[1:])
    if len(software)>32768: raise ValueError("boot window exceeded")
    # Use exclusive creation so a pre-existing path (device or file) is never overwritten.
    with output.open("xb") as f:
        f.truncate(128*1024*1024)
        f.write(parts[0])
        f.seek(16*512)
        f.write(software)

def main():
    p=argparse.ArgumentParser()
    for name in ("boot","loader","kernel","payload","output"): p.add_argument(name,type=Path)
    a=p.parse_args()
    image(a.boot,a.loader,a.kernel,a.payload,a.output)
if __name__=="__main__": main()
