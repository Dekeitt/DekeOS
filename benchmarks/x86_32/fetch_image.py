"""Acquire only the exact, previously validated Kolibri release bytes.
Upstream compresses older builds in place (.img -> .img.zst); both official
names are tried and the hash always covers the decompressed image.
An optional authorized HTTPS mirror may restore an expired upstream nightly.
No fallback to a different build; no image in the published artifacts.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from urllib.parse import urlsplit

VERSION="0.7.7.0-9286-g3bab28f5"
SHA256="739df3f2ece9d09ad2a57feed3e8788115ee6c4810a568af627e8f30883c012b"
OFFICIAL=f"https://builds.kolibrios.org/ci/{VERSION}/en_US/kolibrios-{VERSION}-en_US.img"

MAX_IMAGE=2097152

def decompress(source, destination):
    """Bounded zstd decompression; the caller verifies the SHA-256."""
    with destination.open("wb") as out:
        with subprocess.Popen(["zstd","-d","-q","-c","--",str(source)],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL) as p:
            data=p.stdout.read(MAX_IMAGE+1)
            if len(data)>MAX_IMAGE: p.kill()
        if len(data)>MAX_IMAGE or p.returncode: raise ValueError("invalid or oversized zstd image")
        out.write(data)

def acquire(destination, report, mirror=None):
    if destination.exists(): raise ValueError("destination already exists")
    temp=destination.with_suffix(".partial")
    packed=destination.with_suffix(".zst.partial")
    record=dict(schema=1,version=VERSION,expected_sha256=SHA256,status="unavailable",attempts=[])
    try:
        for label,url in [("official",OFFICIAL),("official-zst",OFFICIAL+".zst"),("configured-mirror",mirror)]:
            if not url: continue
            attempt=dict(source=label)
            record["attempts"].append(attempt)
            parsed=urlsplit(url)
            if parsed.scheme!="https" or not parsed.hostname or parsed.username or parsed.password or parsed.fragment:
                attempt["status"]="invalid-https-url"
                continue
            compressed=label=="official-zst"
            target=packed if compressed else temp
            try:
                # Reject redirects to non-HTTPS and never log the configured URL.
                result=subprocess.run(["curl","--fail","--silent","--location","--proto","=https",
                    "--proto-redir","=https","--connect-timeout","15","--max-time","60",
                    "--retry","2","--retry-max-time","120","--max-filesize",str(MAX_IMAGE),
                    "-o",str(target),"--write-out","%{http_code}","--",url],
                    capture_output=True,text=True,timeout=200)
                attempt.update(curl_exit=result.returncode,http_status=result.stdout.strip())
                if result.returncode:
                    attempt["status"]="download-failed";continue
                if compressed:
                    try: decompress(packed,temp)
                    except (OSError,ValueError):
                        attempt["status"]="decompression-failed";continue
                digest=hashlib.sha256(temp.read_bytes()).hexdigest()
                attempt["sha256"]=digest
                if digest!=SHA256:
                    attempt["status"]="hash-mismatch";continue
                temp.replace(destination)
                attempt["status"]="verified";record["status"]="verified";return True
            except subprocess.TimeoutExpired:
                attempt["status"]="timeout"
            finally:
                temp.unlink(missing_ok=True);packed.unlink(missing_ok=True)
        return False
    finally:
        report.write_text(json.dumps(record,indent=2)+"\n")

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("destination",type=Path);p.add_argument("report",type=Path);a=p.parse_args()
    verified=acquire(a.destination,a.report,os.environ.get("KOLIBRI_IMAGE_MIRROR"))
    # Statuses only: the report never contains the configured mirror URL.
    print("KOLIBRI",a.report.read_text())
    if not verified:
        raise SystemExit("Exact Kolibri image unavailable or hash mismatch; bare IA-32 results remain valid; no paired comparison performed.")
