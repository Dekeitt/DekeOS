import unittest
from run import parse,EXPECTED,cmd
def fixture(cpl=3):
    return f"NB X86 READY 32 {cpl}\n".encode()+b"".join(f"NB X86 SAMPLE {n:016x} {EXPECTED:016x}\n".encode() for n in range(1,12))+b"NB X86 DONE\n"
class Protocol(unittest.TestCase):
    def test_correct(self):
        self.assertEqual(parse(fixture(),"kolibri")["ticks"],list(range(2,12)))
        self.assertEqual(parse(fixture(0),"bare")["cpl"],0)
    def test_wrong_privilege(self):
        with self.assertRaises(ValueError): parse(fixture(0),"kolibri")
    def test_checksum(self):
        with self.assertRaises(ValueError): parse(fixture().replace(f"{EXPECTED:016x}".encode(),b"0000000000000000",1),"kolibri")
    def test_missing(self):
        with self.assertRaises(ValueError): parse(fixture()[:-20],"kolibri")
    def test_clocks(self):
        self.assertIn("-icount",cmd("x","kolibri","icount"))
        self.assertNotIn("-icount",cmd("x","bare","wall"))
if __name__=="__main__": unittest.main()
