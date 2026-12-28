import unittest
from ipc_diagnostic import parse,summarize

def raw(ticks=10):
    return ("NB IPC FREQ 1000000\n"+"".join(f"NB IPC RTT {s} {i} {ticks} 100 {101 if i==10 else 100}\n" for s in (8,64) for i in range(44))).encode()

class Diagnostic(unittest.TestCase):
    def test_parse(self):
        r=parse(raw())
        self.assertEqual(len(r["rows"]),88)
        self.assertEqual(sum(x["warmup"] for x in r["rows"]),8)
    def test_corrupt(self):
        for v in (raw()[:-30],raw()+raw(),raw().replace(b" 10 100 100",b" 0 100 100",1),raw().replace(b"100 101",b"100 99",1)):
            with self.assertRaises(ValueError): parse(v)
    def test_paired(self):
        pairs=[dict(order=["control","candidate"] if i%2==0 else ["candidate","control"],reports=dict(control=parse(raw(10)),candidate=parse(raw(8)))) for i in range(4)]
        d=summarize(pairs)["8"]
        self.assertAlmostEqual(d["median_ratio"],.8)
        self.assertEqual(d["modes"]["control"]["tick_crossed_count"],4)
        self.assertEqual(len(d["modes"]["control"]["all_us"]["samples"]),160)
        pairs[1]["order"]=["control","candidate"]
        with self.assertRaises(ValueError): summarize(pairs)
if __name__=="__main__": unittest.main()
