import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
from types import SimpleNamespace
import fetch_image as f

class Fetch(unittest.TestCase):
    def test_exact_fallback_and_mismatch(self):
        for good in (True,False):
            with tempfile.TemporaryDirectory() as td:
                dest=Path(td)/"image.img";report=Path(td)/"report.json"
                def curl(args,**kwargs):
                    if args[-1] in (f.OFFICIAL,f.OFFICIAL+".zst"):
                        return SimpleNamespace(returncode=22,stdout="404")
                    Path(args[args.index("-o")+1]).write_bytes(b"exact" if good else b"different")
                    return SimpleNamespace(returncode=0,stdout="200")
                with patch.object(f,"SHA256",hashlib.sha256(b"exact").hexdigest()),patch.object(f.subprocess,"run",side_effect=curl):
                    self.assertEqual(f.acquire(dest,report,"https://mirror.example/image"),good)
                r=json.loads(report.read_text())
                self.assertEqual(r["attempts"][0]["http_status"],"404")
                self.assertEqual(r["status"],"verified" if good else "unavailable")
                self.assertEqual(dest.exists(),good)
                self.assertFalse(dest.with_suffix(".partial").exists())
    def test_http_mirror_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            dest=Path(td)/"image.img";report=Path(td)/"report.json"
            with patch.object(f.subprocess,"run",return_value=SimpleNamespace(returncode=22,stdout="404")) as run:
                self.assertFalse(f.acquire(dest,report,"http://example.org/image"))
                self.assertEqual(run.call_count,2) # official names only
            self.assertEqual(json.loads(report.read_text())["attempts"][2]["status"],"invalid-https-url")
    def compressed(self, payload, expected):
        with tempfile.TemporaryDirectory() as td:
            dest=Path(td)/"image.img";report=Path(td)/"report.json"
            real=f.subprocess.run
            def curl(args,**kwargs):
                if not args[-1].endswith(".zst"): return SimpleNamespace(returncode=22,stdout="404")
                Path(args[args.index("-o")+1]).write_bytes(payload)
                return SimpleNamespace(returncode=0,stdout="200")
            with patch.object(f,"SHA256",hashlib.sha256(expected).hexdigest()),patch.object(f.subprocess,"run",side_effect=curl):
                ok=f.acquire(dest,report)
            self.assertEqual([p.name for p in Path(td).iterdir() if p.name.endswith("partial")],[])
            return ok,dest.read_bytes() if dest.exists() else None,json.loads(report.read_text())["attempts"][1]["status"]
    def pack(self, data):
        return subprocess.run(["zstd","-q","-c"],input=data,stdout=subprocess.PIPE,check=True).stdout
    def test_official_zst(self):
        self.assertEqual(self.compressed(self.pack(b"exact"),b"exact"),(True,b"exact","verified"))
        self.assertEqual(self.compressed(self.pack(b"other"),b"exact"),(False,None,"hash-mismatch"))
        self.assertEqual(self.compressed(b"not zstd",b"exact"),(False,None,"decompression-failed"))
        big=bytes(f.MAX_IMAGE+1)
        self.assertEqual(self.compressed(self.pack(big),big),(False,None,"decompression-failed"))
if __name__=="__main__":unittest.main()
