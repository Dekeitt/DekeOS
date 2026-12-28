import unittest
from gpu_wait_performance import parse, compare

KINDS=[256,257,262,259,261,260,259,263,258]


def serial(backend):
    rows=[f"GPU WAIT backend={backend}\n"]
    for n,kind in enumerate(KINDS,1):
        rows.append(f"GPU CMD seq={n} kind={kind} fence={n} probes={2 if backend=='irq' else 50} waits={int(backend=='irq')} irq={int(backend=='irq')} ticks=10\n")
    if backend=="irq":rows.append("GPU IRQ total=9 used=9 config=0 empty=0\n")
    return ''.join(rows).encode()


class GpuWaitTest(unittest.TestCase):
    def test_parser(self):
        self.assertEqual(len(parse(serial("irq"),"irq",100)["commands"]),9)
        self.assertEqual(parse(serial("poll"),"poll",100)["commands"][0]["guest_ms"],100)
        with self.assertRaises(AssertionError):parse(serial("irq").replace(b"fence=3",b"fence=2"),"irq",100)
        with self.assertRaises(AssertionError):parse(serial("irq").replace(b"config=0",b"config=1"),"irq",100)
    def test_compare(self):
        a={**parse(serial("poll"),"poll",100),"captures":1,"dynamic_pages":104,"samples":[]}
        b={**parse(serial("irq"),"irq",100),"captures":1,"dynamic_pages":104,"samples":[]}
        compare(a,b)
        b["commands"][4]["kind"]=260
        with self.assertRaises(AssertionError):compare(a,b)
