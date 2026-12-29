"""Run an isolated guest or an already prepared local console; validate full protocol."""
import argparse
import json
from pathlib import Path
import platform
import time

from report import assemble, PROFILES

def run(args):
    import pexpect  # dedicated workflow only
    command=args.command
    if not command or command[0]=="--": command=command[1:]
    if not command: raise ValueError("missing emulator command")
    if args.attach_only and (len(command)!=3 or command[:2]!=["telnet","127.0.0.1"] or not command[2].isdigit() or not 1<=int(command[2])<=65535 or not args.roundtrip_command):
        raise ValueError("prepared guest requires a local telnet console and command")
    if args.roundtrip_command and not args.prompt:
        raise ValueError("interactive command requires prompt")
    args.output.parent.mkdir(parents=True,exist_ok=True)
    logpath=args.output.with_suffix(".log")
    start=time.monotonic_ns(); ready=None; child=None
    meta={"system":args.system,"profile":args.profile,"commit":args.revision,
          "source":args.source,"configured_guest_ram_mib":args.ram_mib,
          "command":command,"host":platform.platform(),"status":"failed"}
    try:
        with logpath.open("w") as log:
            child=pexpect.spawn(command[0],command[1:],encoding="ascii",codec_errors="replace",
                                timeout=args.timeout,echo=False,maxread=4096,cwd=args.cwd)
            child.logfile_read=log; child.delaybeforesend=0
            if args.roundtrip_command:
                child.expect_exact(args.prompt); ready=time.monotonic_ns()
                child.sendline(args.roundtrip_command)
            else:
                child.expect(r"(?m)^NBGUEST READY\r*\n"); ready=time.monotonic_ns()
            child.expect(r"(?m)^NB2 DONE "+args.profile+r"\r*\n")
            if args.roundtrip_command:
                child.expect_exact(args.prompt)
            else:
                child.expect(r"(?m)^NBGUEST DONE 0\r*\n")
            finished=time.monotonic_ns()
        text=logpath.read_text(errors="replace")
        report=assemble(text,args.profile,args.system,args.revision,args.source,args.ram_mib)
        meta.update(status="measured",report=report,
                    **{"host_attach_to_prompt_ns" if args.attach_only else "host_boot_to_marker_ns":ready-start},
                    host_command_to_completion_ns=finished-ready,
                    boot_marker="prompt" if args.roundtrip_command else "guest init script",
                    guest_metadata=[s for s in text.splitlines() if s.startswith("NBMETA ")])
    except Exception as exc:
        meta["reason"]=str(exc)[:2000]
        raise
    finally:
        if child is not None: child.close(force=True)
        args.output.write_text(json.dumps(meta,indent=2)+"\n")
        print(args.system+": "+meta["status"])

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--system",required=True);p.add_argument("--profile",choices=PROFILES,required=True)
    p.add_argument("--source",required=True);p.add_argument("--revision",required=True)
    p.add_argument("--ram-mib",type=int,required=True);p.add_argument("--output",type=Path,required=True)
    p.add_argument("--timeout",type=int,default=300)
    p.add_argument("--cwd");p.add_argument("--prompt");p.add_argument("--roundtrip-command");p.add_argument("--attach-only",action="store_true")
    p.add_argument("command",nargs=argparse.REMAINDER)
    args=p.parse_args()
    if args.ram_mib<=0 or not 1<=args.timeout<=1800:p.error("invalid RAM or timeout")
    run(args)
if __name__=="__main__":main()
