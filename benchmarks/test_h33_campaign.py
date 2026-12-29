import unittest
from collections import Counter
from h33_campaign import orders, summarize, COMPUTE, NANO, report_values
from compute_matrix import EXPECTED

class CampaignTest(unittest.TestCase):
    def test_designs(self):
        for modes,reps,rounds in ((COMPUTE,2,36),(NANO,2,20)):
            plan=orders(modes,reps)
            self.assertEqual(len(plan),rounds)
            for i in range(len(modes)):
                self.assertEqual(Counter(row[i] for row in plan),dict.fromkeys(modes,rounds//len(modes)))
            adjacent=Counter((a,b) for row in plan for a,b in zip(row,row[1:]))
            self.assertEqual(len(adjacent),len(modes)*(len(modes)-1))
            self.assertEqual(set(adjacent.values()),{rounds//len(modes)})
    def test_summary(self):
        modes=("a","b","c")
        rows=[dict(order=list(order),reports={m:dict(frequency=100,values=[100+i*10]*10) for i,m in enumerate(modes)}) for order in orders(modes,1)]
        d=summarize(rows,modes,1)
        self.assertEqual(d["pairwise_ratios"]["a/b"]["median"],100/110)
        self.assertEqual(d["pairwise_ratios"]["a/b"]["wins"],6)
        self.assertEqual(len(d["aggregate"]["a"]["samples"]),60)
        with self.assertRaises(ValueError): summarize(rows[:-1],modes,1)
        rows[0]["reports"]["a"]["values"]=[400]*10
        self.assertEqual(summarize(rows,modes,1)["unstable"],["a"])
        rows[0]["reports"]["a"]["frequency"]=101
        with self.assertRaises(ValueError): summarize(rows,modes,1)
    def test_compute_aliases(self):
        raw=dict(system="NanoOS-EL0",iterations=100000,checksum=EXPECTED,
            frequency=1000000,samples_ticks=[100]*10,
            machine="virt-8.2,virtualization=off,secure=off,gic-version=2",memory_mib=32,cpu="cortex-a53",accel="tcg")
        for mode in NANO: self.assertEqual(report_values(mode,raw)["values"],[100]*10)
        raw["checksum"]-=1
        with self.assertRaises(ValueError): report_values("h33",raw)
