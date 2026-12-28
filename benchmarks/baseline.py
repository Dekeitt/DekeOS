"""Retrieve a previous successful main CI report, without executing its contents."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

def gh(*args):
    return subprocess.check_output(["gh",*args],text=True)

def main():
    target=Path(sys.argv[1])
    workflow=sys.argv[2] if len(sys.argv)>2 else "ci.yml"
    artifact=sys.argv[3] if len(sys.argv)>3 else "nanobench"
    filename=sys.argv[4] if len(sys.argv)>4 else "nanobench.json"
    repo=os.environ["GITHUB_REPOSITORY"]
    current=int(os.environ["GITHUB_RUN_ID"])
    runs=json.loads(gh("api",f"repos/{repo}/actions/workflows/{workflow}/runs?branch=main&event=push&status=success&per_page=30"))["workflow_runs"]
    for run in runs:
        if run["id"]>=current or run["head_sha"]==os.environ["GITHUB_SHA"]:
            continue
        artifacts=json.loads(gh("api",f"repos/{repo}/actions/runs/{run['id']}/artifacts"))["artifacts"]
        if not any(a["name"]==artifact and not a["expired"] for a in artifacts):
            continue
        with tempfile.TemporaryDirectory() as d:
            gh("run","download",str(run["id"]),"--repo",repo,"--name",artifact,"--dir",d)
            report=json.loads((Path(d)/filename).read_text())
            if report["schema"]!=1 or report["commit"]!=run["head_sha"]:
                raise ValueError("invalid baseline identity")
            target.write_text(json.dumps(report))
            print("Baseline:",run["id"],run["head_sha"])
            return
    print("No previous successful main NanoBench artifact; bootstrap run")

if __name__=="__main__":
    main()
