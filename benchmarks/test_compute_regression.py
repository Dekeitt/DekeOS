import copy
import unittest
from compute_matrix import SYSTEMS,EXPECTED,orders
from compute_regression import REPEATS,make_report
from syscall_campaign import BOOTS
from baremetal.syscall_protocol import OPS,CALLS

class TrendTest(unittest.TestCase):
    def inputs(self):
        modes=["bare-mmu","bare","nano"]
        host={"machine":"test","qemu":"test","cpu":"test"}
        freq=62500000
        matrix=dict(schema=1,workload="arm64-lcg-100000-v1",reference=modes[0],repeats=REPEATS,host=host,rounds=[
            dict(order=order,reports={m:dict(system=SYSTEMS[m],iterations=100000,checksum=EXPECTED,
            frequency=freq,samples_ticks=[100]*10) for m in modes}) for order in orders(modes,REPEATS)])
        boot=dict(schema=1,system="NanoOS-EL0",calls_per_batch=CALLS,frequency=freq,
                  operations={op:dict(warmup_ticks=100,samples_ticks=[100]*10) for op in OPS})
        svc=dict(schema=1,workload="nano-abi-v1-batches-1000",commit="sha",host=host,boots=[boot]*BOOTS)
        return matrix,svc
    def test_independent_boot_medians(self):
        m,s=self.inputs()
        report=make_report(m,s,"sha")
        self.assertEqual(report["metrics"]["compute/nano/paired-ratio"]["samples"],[1.0]*24)
        self.assertEqual(len(report["metrics"]["syscall/info-version/boot-median"]["samples"]),BOOTS)
        self.assertIn("/24 rounds/20 syscall boots",report["platform"])
    def test_isolated_spike_is_not_p95(self):
        m,s=self.inputs()
        slow=copy.deepcopy(s["boots"][0])
        for op in OPS: slow["operations"][op]["samples_ticks"]=[400]*10
        s["boots"]=[slow]+s["boots"][1:]
        for r in m["rounds"][0]["reports"].values(): r["samples_ticks"]=[400]*10
        for name,d in make_report(m,s,"sha")["metrics"].items():
            self.assertEqual(d["p95"],d["median"],name)
            if "ratio" not in name: self.assertEqual(d["max"],4*d["median"],name)
    def test_reject_old_campaign_size(self):
        m,s=self.inputs()
        s["boots"]=s["boots"][:5]
        with self.assertRaises(ValueError): make_report(m,s,"sha")
    def test_reject_incomplete_matrix(self):
        m,s=self.inputs()
        m["rounds"].pop()
        with self.assertRaises(ValueError): make_report(m,s,"sha")
