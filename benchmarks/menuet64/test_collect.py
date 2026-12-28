import struct
import unittest
from collect import parse,CHECKSUM
def fixture(cpl=3):
    return struct.pack("<8sQQ",b"NBM64V1\0",11,cpl)+b"".join(struct.pack("<QQ",n,CHECKSUM) for n in range(1,12))
class Protocol(unittest.TestCase):
    def test_valid(self): self.assertEqual(parse(fixture())["ticks"],list(range(2,12)))
    def test_privilege(self):
        with self.assertRaises(ValueError): parse(fixture(0))
    def test_short(self):
        with self.assertRaises(ValueError): parse(fixture()[:-1])
    def test_bad_checksum(self):
        with self.assertRaises(ValueError): parse(fixture()[:-8]+b"\0"*8)
if __name__=="__main__": unittest.main()
