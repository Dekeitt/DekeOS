import struct
import tempfile
import unittest
from pathlib import Path
from make_fat16 import make, LARGE, TOTAL, SECTOR, ROOT, DATA, NOTE_LBA, ORIGINAL, WELCOME

class ImageTests(unittest.TestCase):
    def test_geometry_and_fragmented_file(self):
        with tempfile.TemporaryDirectory() as work:
            p=Path(work)/"new.img"
            make(p)
            b=p.read_bytes()
            self.assertEqual(len(b),TOTAL*SECTOR)
            self.assertEqual(b[510:512],b"\x55\xaa")
            self.assertEqual(struct.unpack_from("<H",b,11)[0],512)
            self.assertEqual(b[SECTOR:33*SECTOR],b[33*SECTOR:65*SECTOR])
            self.assertEqual(b[ROOT*SECTOR:ROOT*SECTOR+11],b"WELCOME TXT")
            self.assertEqual(b[DATA*SECTOR:(DATA+1)*SECTOR]+b[(DATA+7)*SECTOR:(DATA+7)*SECTOR+188],WELCOME)
            self.assertEqual(b[NOTE_LBA*SECTOR:NOTE_LBA*SECTOR+len(ORIGINAL)],ORIGINAL)
    def test_large_files_are_optional_and_mirrored(self):
        with tempfile.TemporaryDirectory() as work:
            small,p=Path(work)/"small.img",Path(work)/"large.img"
            make(small)
            make(p,large=True)
            a,b=small.read_bytes(),p.read_bytes()
            self.assertEqual(b[SECTOR:33*SECTOR],b[33*SECTOR:65*SECTOR])
            self.assertEqual(a[ROOT*SECTOR:ROOT*SECTOR+128],b[ROOT*SECTOR:ROOT*SECTOR+128])
            self.assertEqual(b[(DATA+198)*SECTOR:(DATA+326)*SECTOR],LARGE)
            self.assertEqual(len(LARGE),65536)
    def test_never_overwrite_existing(self):
        with tempfile.TemporaryDirectory() as work:
            p=Path(work)/"existing.img"
            p.write_bytes(b"keep")
            with self.assertRaises(FileExistsError):
                make(p)
            self.assertEqual(p.read_bytes(),b"keep")
