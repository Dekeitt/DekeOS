"""Record actual Git revisions, including the west manifest project."""
import json
import subprocess
import sys
from pathlib import Path

def read_revisions(workspace):
    root=Path(workspace).resolve()
    zephyr=(root/"zephyr").resolve()
    expected=subprocess.check_output(
        ["git","-C",str(zephyr),"rev-parse","--verify","HEAD"],text=True
    ).strip()
    rows=subprocess.check_output(
        ["west","list","-f","{name}\t{abspath}\t{revision}"],cwd=root,text=True
    ).splitlines()
    projects=[]
    found=False
    for row in rows:
        name,raw_path,requested=row.split("\t")
        path=Path(raw_path).resolve()
        actual=None
        if path.is_dir() and (path/".git").exists():
            actual=subprocess.check_output(
                ["git","-C",str(path),"rev-parse","--verify","HEAD"],text=True
            ).strip()
        # West calls its self project "manifest" in some versions, not "zephyr".
        if path==zephyr:
            if actual!=expected: raise ValueError("Zephyr checkout identity mismatch")
            found=True
        projects.append(dict(name=name,path=str(path.relative_to(root)),requested=requested,actual=actual))
    if not found: raise ValueError("Zephyr manifest path absent")
    return projects

def main():
    Path(sys.argv[1]).write_text(json.dumps(read_revisions(Path.cwd()),indent=2)+"\n")

if __name__=="__main__":
    main()
