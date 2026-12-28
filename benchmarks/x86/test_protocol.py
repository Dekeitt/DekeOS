import unittest
from run import parse,command,EXPECTED

def serial():
    return ("NB X86 READY 64\n"+"".join(f"NB X86 SAMPLE {n:016x} {EXPECTED:016x}\n" for n in range(1,12))+"NB X86 DONE\n").encode()

class Protocol(unittest.TestCase):
    def test_valid(self):
        r=parse(serial())
        self.assertEqual(r["samples_ticks"],list(range(2,12)))
        self.assertEqual(r["warmup_ticks"],1)
    def test_wrong_checksum(self):
        with self.assertRaises(ValueError): parse(serial().replace(f"{EXPECTED:016x}".encode(),b"0000000000000000",1))
    def test_incomplete(self):
        with self.assertRaises(ValueError): parse(serial().rsplit(b"NB X86 DONE",1)[0])
    def test_zero_time(self):
        with self.assertRaises(ValueError): parse(serial().replace(b"0000000000000001",b"0000000000000000",1))
    def test_wrong_mode(self):
        with self.assertRaises(ValueError): parse(serial().replace(b"READY 64",b"READY 32"))
    def test_clock_modes(self):
        self.assertIn("-icount",command("ref.elf","icount"))
        self.assertNotIn("-icount",command("ref.elf","wall"))
        with self.assertRaises(ValueError): command("ref.elf","unknown")
if __name__=="__main__": unittest.main()
