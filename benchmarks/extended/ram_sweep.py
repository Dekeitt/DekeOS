"""A sweep of explicit tested VM capacities: no extrapolation or failure diagnosis."""
import argparse
import json
from pathlib import Path
def summarize(entries):
    seen=set();rows=[]
    for e in entries:
        ram=e["configured_guest_ram_mib"]
        if type(ram)!=int or ram<=0 or ram in seen or e["status"] not in ("measured","failed","unavailable"):
            raise ValueError("invalid or duplicate sweep entry")
        seen.add(ram);rows.append({"ram_mib":ram,"status":e["status"],"reason":e.get("reason")})
    tested=sorted(x["ram_mib"] for x in rows if x["status"]=="measured")
    return {"minimum_successful_tested_mib":tested[0] if tested else None,
            "tested":sorted(rows,key=lambda x:x["ram_mib"]),
            "scope":"Successful configured capacity for this exact workload, not occupied RAM or proof that lower capacities cannot boot. Failure may be infrastructure, timeout or workload."}
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("reports",type=Path,nargs="+")
    p.add_argument("--output",type=Path,required=True);a=p.parse_args()
    rs=[json.loads(x.read_text()) for x in a.reports]
    if len({(x["system"],x["profile"],x["commit"],x["source"]) for x in rs})!=1: raise ValueError("mixed sweep identity")
    a.output.write_text(json.dumps(summarize(rs),indent=2)+"\n")
if __name__=="__main__":main()
