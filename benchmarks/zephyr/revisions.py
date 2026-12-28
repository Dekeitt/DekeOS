"""Record actual Git revisions even when west leaves inactive projects uncloned."""
import json
import subprocess
import sys
from pathlib import Path

def main():
    rows = subprocess.check_output(
        ["west", "list", "-f", "{name}\t{abspath}\t{revision}"], text=True
    ).splitlines()
    projects = []
    for row in rows:
        name, path, requested = row.split("\t")
        path = Path(path)
        # A missing optional project is not a checkout and must not be
        # represented as if its requested revision was actually built.
        actual = None
        if path.is_dir() and (path/".git").exists():
            actual = subprocess.check_output(
                ["git", "-C", str(path), "rev-parse", "--verify", "HEAD"], text=True
            ).strip()
        projects.append(dict(name=name, requested=requested, actual=actual))
    if not any(p["name"] == "zephyr" and p["actual"] for p in projects):
        raise ValueError("Zephyr checkout absent")
    Path(sys.argv[1]).write_text(json.dumps(projects, indent=2)+"\n")

if __name__ == "__main__":
    main()
