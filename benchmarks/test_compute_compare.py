import unittest
from compute_compare import compare

class ComputeCompareTest(unittest.TestCase):
    def reports(self):
        x=1
        for _ in range(100000):
            x=(x*6364136223846793005+1)&((1<<64)-1)
        a=dict(system="baremetal-arm64",iterations=100000,checksum=x,frequency=62500000,samples_ticks=[100]*10)
        return a,dict(a,system="NanoOS-EL0",samples_ticks=[125]*10)
    def test_ratio(self):
        a,b=self.reports()
        r=compare(a,b)
        self.assertAlmostEqual(r["nano_to_bare_time_ratio"],1.25)
        self.assertAlmostEqual(r["relative_throughput"],.8)
    def test_invalid(self):
        a,b=self.reports()
        for change in (dict(checksum=0),dict(frequency=1),dict(samples_ticks=[0]*10),dict(iterations=1)):
            with self.assertRaises(ValueError): compare(a,dict(b,**change))
