import unittest
from block_performance import parse, compare


CASE=b"""TIMER: frequency=100 Hz
BLOCK: backend=irq
BLOCK REQUEST seq=1 kind=0 lba=0 probes=2 waits=1 irq=1 ticks=5
BLOCK IRQ total=1 used=1 config=0 empty=0
PERSIST: initial=1000 ro=0
APPS: contexts=4 private_pages=25 mailbox=984 free=896
PERSIST: restored=1000 reads=1 writes=0 flushes=0
"""


class BlockPerfTest(unittest.TestCase):
    def test_irq_stats(self):
        d=parse(CASE,"irq")
        self.assertEqual(d["requests"][0]["guest_ms"],50)
        self.assertEqual(d["dynamic_pages"],104)
        with self.assertRaises(AssertionError):
            parse(CASE.replace(b"waits=1",b"waits=0"),"irq")
        with self.assertRaises(AssertionError):
            parse(CASE.replace(b"config=0",b"config=1"),"irq")

    def test_poll_and_compare(self):
        poll=CASE.replace(b"backend=irq",b"backend=poll").replace(b"probes=2 waits=1 irq=1",b"probes=200 waits=0 irq=0")
        a={"sessions":[{**parse(poll,"poll"),"phase":"write","captures":1}]}
        b={"sessions":[{**parse(CASE,"irq"),"phase":"write","captures":1}]}
        compare(a,b,20)
        with self.assertRaises(AssertionError):
            compare(b,a,20)
