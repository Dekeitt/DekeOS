import struct
import tempfile
import unittest
from pathlib import Path
from make_fat16 import make, TOTAL, SECTOR, ROOT, DATA, NOTE_LBA, ORIGINAL, WELCOME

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
    def test_never_overwrite_existing(self):
        with tempfile.TemporaryDirectory() as work:
            p=Path(work)/"existing.img"
            p.write_bytes(b"keep")
            with self.assertRaises(FileExistsError):
                make(p)
            self.assertEqual(p.read_bytes(),b"keep")
