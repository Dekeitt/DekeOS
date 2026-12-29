"""One-host replays of explicit, independently CI-verified commits.
Run the current canonical benchmark harness against archived guest sources.
A successful replay creates only an unapproved policy candidate.
"""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from compute_regression import REPEATS
from regression_policy import calibrate,policy_filename

ROOT=Path(__file__).resolve().parents[1]
SHA=re.compile(r'[0-9a-f]{40}')
REPO=re.compile(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+')

def plan(d):
    if (d.get('schema'),d.get('system'))!=(1,'NanoOS-compute-trends-v1'):raise ValueError('unknown calibration manifest')
    rows=d['commits']
    if len(rows)!=10 or [r['role'] for r in rows]!=['train']*8+['holdout']*2:raise ValueError('eight chronological train and two holdout commits required')
    if any(not SHA.fullmatch(r['sha']) or type(r['run_id']) is not int or r['run_id']<=0 for r in rows):raise ValueError('invalid revision or run ID')
    if len({r['sha'] for r in rows})!=10 or len({r['run_id'] for r in rows})!=10:raise ValueError('duplicate revision or run')
    return rows

def verify(rows,repo):
    if not REPO.fullmatch(repo):raise ValueError('invalid repository')
    started=[]
    for r in rows:
        d=json.loads(subprocess.check_output(['gh','api',f'repos/{repo}/actions/runs/{r["run_id"]}'],text=True,timeout=60))
        if (d['head_sha'],d['status'],d['conclusion'],d['event'],d['name'])!=(r['sha'],'completed','success','push','NanoBench ARM64 compute'):
            raise ValueError(f'not a verified successful compute run: {r["run_id"]}')
        started.append(d['created_at'])
        subprocess.run(['git','merge-base','--is-ancestor',r['sha'],'HEAD'],cwd=ROOT,check=True)
    if started!=sorted(started):raise ValueError('manifest is not chronological')


def replay_order(rows):
    # Holdouts are chronologically newer commits, but their measurement order
    # is interleaved so monotonic host drift does not exclusively affect them.
    return [rows[i] for i in (0,8,1,2,3,4,9,5,6,7)]


def main(a):
    rows=plan(json.loads(a.manifest.read_text()));verify(rows,a.repo)
    a.output.mkdir(parents=True,exist_ok=False)
    out=a.output.resolve();work=a.work.resolve();work.mkdir(parents=True,exist_ok=False)
    clean_env={k:v for k,v in os.environ.items() if k not in ('GH_TOKEN','GITHUB_TOKEN','ACTIONS_RUNTIME_TOKEN','ACTIONS_ID_TOKEN_REQUEST_TOKEN')}
    def run(cmd,cwd=ROOT,env=clean_env):subprocess.run([str(x) for x in cmd],cwd=cwd,env=env,check=True)
    if subprocess.check_output(['zig','version'],text=True).strip()!='0.15.2':raise ValueError('Zig 0.15.2 required')
    bare=work/'bare.elf';mmu=work/'bare-mmu.elf'
    flags=['zig','cc','-target','aarch64-freestanding-none','-O2','-ffreestanding','-fno-stack-protector','-nostdlib']
    run(flags+['-Wl,-T,benchmarks/baremetal/link.ld','benchmarks/baremetal/start.S','benchmarks/baremetal/main.c','benchmarks/baremetal/work.S','-o',bare])
    run(flags+['-DNB_MMU','-Wl,-T,benchmarks/baremetal/link_mmu.ld','benchmarks/baremetal/start_mmu.S','benchmarks/baremetal/main.c','benchmarks/baremetal/work.S','-o',mmu])
    reports={}
    for i,r in enumerate(replay_order(rows)):
        sha=r['sha'];src=work/sha;src.mkdir();dest=out/sha;dest.mkdir()
        print(f'NB CAL REPLAY {i+1}/10 {sha} {r["role"]}',flush=True)
        arc=work/'source.tar'
        with arc.open('wb') as f:subprocess.run(['git','archive',sha],cwd=ROOT,stdout=f,env=clean_env,check=True)
        run(['tar','-xf',arc,'-C',src]);arc.unlink()
        p=src/'src/arch/aarch64/boot.S';s=p.read_text();anchor='    msr cpacr_el1, x1'
        if s.count(anchor)!=1:raise ValueError('unexpected compute instrumentation anchor')
        p.write_text(s.replace(anchor,anchor+'\n    mrs x1, cntkctl_el1\n    orr x1, x1, #1\n    msr cntkctl_el1, x1'))
        env=dict(clean_env,GITHUB_SHA=sha)
        run(['zig','build','shell-image','-Dcompute-benchmark=true'],cwd=src,env=env)
        image=src/'zig-out/bin/nano-shell.elf'
        run([sys.executable,'benchmarks/compute_matrix.py','--profile',f'bare-mmu={mmu}','--profile',f'bare={bare}','--profile',f'nano={image}','--repeats',REPEATS,'--output',dest/'compute-matrix.json'],env=env)
        run([sys.executable,'benchmarks/syscall_campaign.py',image,dest/'syscall-campaign.json','--source-commit',sha],env=env)
        run([sys.executable,'benchmarks/compute_regression.py','--matrix',dest/'compute-matrix.json','--syscalls',dest/'syscall-campaign.json','--commit',sha,'--output',dest/'compute-regression.json'],env=env)
        reports[sha]=json.loads((dest/'compute-regression.json').read_text())
    provenance=dict(schema=1,canonical_harness_commit=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),manifest=json.loads(a.manifest.read_text()),execution_order=[r['sha'] for r in replay_order(rows)],platforms=sorted({r['platform'] for r in reports.values()}),limitation='Ten distinct successful source revisions on one hosted runner; independent guest boots, one host session, not between-day hardware validation. No automatic policy approval.')
    def write(name,d): (out/name).write_text(json.dumps(d,indent=2,allow_nan=False)+'\n')
    write('provenance.json',provenance)
    try:
        result=calibrate([reports[r['sha']] for r in rows[:8]],[reports[r['sha']] for r in rows[8:]],'tcg')
    except ValueError as e:
        write('rejected.json',dict(reason=str(e),approved=False));raise
    for f in result['holdout_findings']:print('NB CAL WARN',f['commit'],f['metric'],f['stat'],f['value'],'>',f['upper'],flush=True)
    write(policy_filename(result['system'],result['platform']),result)
    print('NB CAL CANDIDATE created; approved=false; review before adding to policies/',flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--manifest',type=Path,required=True);p.add_argument('--output',type=Path,required=True);p.add_argument('--work',type=Path,required=True);p.add_argument('--repo',required=True)
    main(p.parse_args())
