import hashlib
import json
from pathlib import Path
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
                    if args[-1]==f.OFFICIAL:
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
                run.assert_called_once()
            self.assertEqual(json.loads(report.read_text())["attempts"][1]["status"],"invalid-https-url")
if __name__=="__main__":unittest.main()
