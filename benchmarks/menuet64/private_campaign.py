"""Local-only paired Menuet64/bare-metal campaign using an authorized image.
Never downloads MenuetOS or publishes/copies an OS image outside a private temp dir.
"""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import shutil
import statistics
import subprocess
import sys
import tempfile
from collect import parse,CHECKSUM
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"x86"))
from compare_os import boot as bare_boot
from nanobench import distribution


def digest(path):
    with path.open('rb') as f: return hashlib.file_digest(f,'sha256').hexdigest()


def command(clock):
    if clock not in ("wall","icount"): raise ValueError("unsupported clock")
    cmd=["qemu-system-x86_64","-machine","pc-q35-8.2","-cpu","Westmere","-accel","tcg","-smp","1","-m","256M",
         "-nic","none","-vga","std","-monitor","none","-serial","none","-no-reboot",
         "-drive","if=floppy,file=private.img,format=raw","-boot","order=a"]
    if clock=="icount":cmd += ["-icount","shift=0,sleep=off"]
    return cmd


def guest(image,app,clock,work):
    # The provided input remains read-only in practice: QEMU/mtools get only the
    # disposable copy. The temporary directory is private and never an artifact.
    work.mkdir(mode=0o700)
    shutil.copyfile(image,work/'private.img')
    shutil.copyfile(app,work/'NANOBEN')
    def mtools(*args):
        return subprocess.run(list(args),cwd=work,check=True,capture_output=True,timeout=10).stdout
    listing=mtools('mdir','-b','-i','private.img','::/').decode('utf-8',errors='strict')
    if any(line.rstrip('/').split('/')[-1].upper()=='NBENCH.BIN' for line in listing.splitlines()):
        raise ValueError('stale NBENCH.BIN on original image; use a clean authorized image')
    mtools('mcopy','-o','-i','private.img','NANOBEN','::/NANOBEN')
    print('In Menuet64, launch NANOBEN from the floppy, wait for NBENCH.BIN and cache flush, then close QEMU normally.',flush=True)
    subprocess.run(command(clock),cwd=work,check=True,timeout=600)
    mtools('mcopy','-i','private.img','::/NBENCH.BIN','result.bin')
    p=work/'result.bin'
    data=p.read_bytes()
    return dict(report_sha256=hashlib.sha256(data).hexdigest(),**parse(data))


def summary(rounds):
    if len(rounds)<6 or len(rounds)%2: raise ValueError('need an even number of at least six independent pairs')
    ratios=[];samples={v:[] for v in ('bare','menuet')}
    for i,r in enumerate(rounds):
        expected=['bare','menuet'] if i%2==0 else ['menuet','bare']
        if r['order']!=expected or set(r['reports'])!=set(expected):raise ValueError('unbalanced campaign')
        bare=r['reports']['bare']['samples_ticks'];menuet=r['reports']['menuet']['ticks']
        if len(bare)!=10 or len(menuet)!=10 or any(type(t) is not int or t<=0 for t in bare+menuet):raise ValueError('invalid workload samples')
        if r['reports']['bare']['checksum']!=CHECKSUM or r['reports']['menuet']['checksum']!=CHECKSUM or r['reports']['menuet']['cpl']!=3:raise ValueError('checksum/privilege mismatch')
        ratios.append(statistics.median(menuet)/statistics.median(bare));samples['bare'].extend(bare);samples['menuet'].extend(menuet)
    return dict(median_paired_time_ratio=statistics.median(ratios),paired_ratios=ratios,metrics_ticks={v:distribution(t) for v,t in samples.items()})


def campaign(a):
    if not a.private_license:raise ValueError('explicit confirmation of authorized private use required')
    if a.rounds<6 or a.rounds%2:raise ValueError('even >=6 paired independent boots required')
    if a.output.exists():raise FileExistsError('refusing to overwrite report')
    for p in (a.image,a.app,a.bare):
        if not p.is_file():raise ValueError(f'not a regular input file: {p.name}')
    image,app,bare=(p.resolve() for p in (a.image,a.app,a.bare))
    if len({image,app,bare})!=3:raise ValueError('distinct image, app and bare reference required')
    hashes={k:digest(v) for k,v in [('original_image_sha256',image),('application_sha256',app),('bare_sha256',bare)]}
    qemu=subprocess.check_output(['qemu-system-x86_64','--version'],text=True).splitlines()[0]
    rounds=[]
    with tempfile.TemporaryDirectory(prefix='nanobench-menuet-private-') as tmp:
        root=Path(tmp)
        for i in range(a.rounds):
            order=['bare','menuet'] if i%2==0 else ['menuet','bare'];reports={}
            print(f'Pair {i+1}/{a.rounds}: {", ".join(order)}',flush=True)
            for v in order:
                reports[v]=bare_boot(bare,'bare',a.clock,root/f'bare-{i}.log') if v=='bare' else guest(image,app,a.clock,root/f'guest-{i}')
            rounds.append(dict(order=order,reports=reports))
        if hashes['original_image_sha256']!=digest(image) or hashes['application_sha256']!=digest(app) or hashes['bare_sha256']!=digest(bare):raise ValueError('input changed during campaign')
    report=dict(schema=1,workload='x86_64-lcg-100000-v1',system='Menuet64',reference='bare-x86_64',version=a.version,provenance=dict(**hashes,machine='pc-q35-8.2',cpu='Westmere',clock_model='tcg-'+a.clock,qemu_version=qemu,host_machine=platform.machine(),host_cpu=next((x for x in Path('/proc/cpuinfo').read_text().splitlines() if x.startswith('model name')),'unknown'),memory_mib=256,vcpu=1),rounds=rounds,**summary(rounds),limitations='Private user-attested guest boots; no OS image included. Same runner and CPU/memory/clock, different graphical and floppy devices and ring privilege. TCG ticks, not physical cycles. Guest execution adapter requires real Menuet validation.')
    with a.output.open('x') as f:json.dump(report,f,indent=2,allow_nan=False);f.write('\n')
    print('Median paired Menuet/bare time ratio:',report['median_paired_time_ratio'])

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for n in ('image','app','bare','output'):p.add_argument('--'+n,type=Path,required=True)
    p.add_argument('--version',required=True);p.add_argument('--clock',choices=('wall','icount'),default='wall');p.add_argument('--rounds',type=int,default=6)
    p.add_argument('--private-license',action='store_true',help='Confirm you are allowed to execute and use a temporary private copy of this image')
    campaign(p.parse_args())
