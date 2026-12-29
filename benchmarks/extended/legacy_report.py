"""Import a captured guest transcript without fabricating guest clocks or provenance."""
import argparse
import hashlib
import json
from pathlib import Path
import re
def parse(text,profile):
    wanted=[f"NBLEG START {profile}","NBLEG CPU 449","NBLEG MEM 385"]
    if profile=="legacy-v1":wanted.append("NBLEG FILE 512")
    elif profile!="oberon-v1":raise ValueError("unknown legacy profile")
    wanted.append(f"NBLEG DONE {profile}")
    seen=[" ".join(line.split()) for line in text.splitlines() if line.startswith("NBLEG ")]
    if seen!=wanted:raise ValueError("incomplete or invalid proof")
    return {"cpu_checksum":449,"memory_checksum":385,"file_verified_bytes":512 if profile=="legacy-v1" else None,
            "timings":None,"status":"imported-proof-only"}
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("--system",choices=("cpm","amigaos","oberon"),required=True)
    p.add_argument("--source",required=True);p.add_argument("--revision",required=True);p.add_argument("--log",required=True,type=Path)
    p.add_argument("--output",required=True,type=Path);a=p.parse_args()
    if not re.fullmatch(r"[a-f0-9]{40}",a.revision):p.error("invalid revision")
    profile="oberon-v1" if a.system=="oberon" else "legacy-v1"
    text=a.log.read_text(errors="replace");report=parse(text,profile)
    report.update(system=a.system,revision=a.revision,source=a.source,profile=profile,transcript_sha256=hashlib.sha256(a.log.read_bytes()).hexdigest(),
                  scope="User supplied transcript; not proof of OS identity or runtime timing.")
    a.output.write_text(json.dumps(report,indent=2)+"\n")
if __name__=="__main__":main()
