import copy
import unittest
from nanobench import distribution
from regression_policy import calibrate,evaluate,policy_filename

def reports(n=10,platform="test-TCG"):
    return [dict(schema=1,system="test",platform=platform,commit=f"{i:040x}",
        metrics={"ipc":dict(unit="us",deterministic=False,**distribution([100,101,102])),
        "pages":dict(unit="pages",deterministic=True,**distribution([4]))}) for i in range(n)]

class Policy(unittest.TestCase):
    def test_require_provenance(self):
        r=reports()
        for train,holdout in ((r[:7],r[7:]),(r[:8],r[7:9])):
            with self.assertRaises(ValueError): calibrate(train,holdout,"tcg")
        r[-1]["platform"]="other"
        with self.assertRaises(ValueError): calibrate(r[:8],r[8:],"tcg")
    def test_holdout_and_budget(self):
        for name,values in (("ipc",[200]),("pages",[5])):
            r=reports()
            r[-1]["metrics"][name].update(distribution(values))
            with self.assertRaises(ValueError): calibrate(r[:8],r[8:],"tcg")
    def test_tail_and_gate(self):
        r=reports()
        p=calibrate(r[:8],r[8:],"tcg")
        with self.assertRaises(ValueError): evaluate(p,r[-1])
        p["approved"]=True
        self.assertEqual(evaluate(p,r[-1]),[])
        r[-1]["metrics"]["ipc"].update(distribution([100,101,200]))
        self.assertEqual({f["level"] for f in evaluate(p,r[-1])},{"WARN"})
        p["profile"]="kvm"
        self.assertIn("FAIL",{f["level"] for f in evaluate(p,r[-1])})
        r[-1]["metrics"]["pages"].update(distribution([5]))
        self.assertTrue(any(f["metric"]=="pages" and f["level"]=="FAIL" for f in evaluate(p,r[-1])))
    def test_bad_stats_and_filename(self):
        r=reports();r[0]["metrics"]["ipc"]["p95"]=100
        with self.assertRaises(ValueError): calibrate(r[:8],r[8:],"tcg")
        self.assertNotEqual(policy_filename("a","b"),policy_filename("ab",""))
if __name__=="__main__": unittest.main()
