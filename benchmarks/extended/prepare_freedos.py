"""Extract and configure the unique bootable FAT floppy from a FreeDOS release ZIP."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import tempfile
import zipfile

def has_file(image,name):
    return subprocess.run(["mdir","-i",str(image),"::"+name],stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL).returncode==0
def prepare(source,output):
    with tempfile.TemporaryDirectory() as temp,zipfile.ZipFile(source) as z:
        tmp=Path(temp); candidates=[]
        for i,item in enumerate(z.infolist()):
            if Path(item.filename).suffix.lower() not in (".img",".ima") or item.file_size not in (360*1024,720*1024,1200*1024,1440*1024,2880*1024):
                continue
            data=z.read(item); image=tmp/f"candidate{i}.img"; image.write_bytes(data)
            if data[510:512]==b"\x55\xaa" and has_file(image,"KERNEL.SYS") and has_file(image,"COMMAND.COM"):
                candidates.append((item.filename,image))
        if not candidates: raise ValueError("no bootable FreeDOS disk with root KERNEL.SYS and COMMAND.COM")
        # Layouts can include multiple floppy capacities; prefer standard 1.44 MiB.
        preferred=[x for x in candidates if x[1].stat().st_size==1440*1024]
        if len(preferred)==1: name,image=preferred[0]
        elif len(candidates)==1: name,image=candidates[0]
        else: raise ValueError("ambiguous boot images: "+str([x[0] for x in candidates]))
        output.write_bytes(image.read_bytes())
        config=tmp/"FDCONFIG.SYS";config.write_bytes(b"SHELL=COMMAND.COM /P\r\n")
        auto=tmp/"FDAUTO.BAT";auto.write_bytes(b"ECHO OFF\r\nHIST.COM\r\n")
        for p in (config,auto):
            subprocess.run(["mcopy","-o","-i",str(output),str(p),"::"+p.name],check=True)
        return name
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("archive",type=Path);p.add_argument("output",type=Path)
    a=p.parse_args();name=prepare(a.archive,a.output)
    print("Selected",name,"archive SHA256",hashlib.sha256(a.archive.read_bytes()).hexdigest())
if __name__=="__main__":main()
