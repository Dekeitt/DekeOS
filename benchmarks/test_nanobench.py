import unittest
from nanobench import distribution, parse, compare

class NanoBenchTest(unittest.TestCase):
    def test_distribution(self):
        self.assertEqual(distribution([3,1,2])["median"],2)
        self.assertEqual(distribution([3,1,2])["p99"],3)
        for bad in ([],[-1],[float("nan")]):
            with self.assertRaises(ValueError): distribution(bad)

    def test_parse(self):
        line='PERF BOOT 32 minimum {"samples":[1,2,3]}'
        self.assertEqual(parse(line)["boot/32/minimum"]["median"],2)
        with self.assertRaises(ValueError): parse(line+"\n"+line)

    def test_regression(self):
        def report(n,det=True):
            return dict(schema=1,system="NanoOS",platform="test",metrics={"a":dict(unit="bytes",deterministic=det,**distribution([n]*9))})
        self.assertEqual(compare(report(10),report(9)),[])
        self.assertEqual(compare(report(10),report(11))[0][0],"FAIL")
        self.assertEqual(compare(report(10,False),report(14,False))[0][0],"WARN")
        with self.assertRaises(ValueError): compare(report(10),dict(report(10),platform="other"))

if __name__=="__main__": unittest.main()
