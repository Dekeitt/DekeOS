import unittest
from compute_matrix import SYSTEMS,EXPECTED,orders
from compute_regression import make_report
from baremetal.syscall_protocol import OPS,CALLS

class TrendTest(unittest.TestCase):
    def inputs(self):
        modes=["bare-mmu","bare","nano"]
        host={"machine":"test","qemu":"test","cpu":"test"}
        freq=62500000
        matrix=dict(schema=1,workload="arm64-lcg-100000-v1",reference=modes[0],repeats=2,host=host,rounds=[
            dict(order=order,reports={m:dict(system=SYSTEMS[m],iterations=100000,checksum=EXPECTED,
            frequency=freq,samples_ticks=[100]*10) for m in modes}) for order in orders(modes,2)])
        boot=dict(schema=1,system="NanoOS-EL0",calls_per_batch=CALLS,frequency=freq,
                  operations={op:dict(warmup_ticks=100,samples_ticks=[100]*10) for op in OPS})
        svc=dict(schema=1,workload="nano-abi-v1-batches-1000",commit="sha",host=host,boots=[boot]*5)
        return matrix,svc
    def test_independent_boot_medians(self):
        m,s=self.inputs()
        report=make_report(m,s,"sha")
        self.assertEqual(report["metrics"]["compute/nano/paired-ratio"]["samples"],[1.0]*12)
        self.assertEqual(len(report["metrics"]["syscall/info-version/boot-median"]["samples"]),5)
    def test_reject_incomplete_matrix(self):
        m,s=self.inputs()
        m["rounds"].pop()
        with self.assertRaises(ValueError): make_report(m,s,"sha")
