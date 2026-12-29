import unittest
from baremetal.syscall_protocol import sample, report, OPS, CALLS
from syscall_campaign import BOOTS, summarize, source_commit
from unittest.mock import patch

class SyscallBenchmarkTest(unittest.TestCase):
    def test_batch_and_units(self):
        samples={}
        for op in OPS:
            for _ in range(11):
                sample(f"NB SVC {op} 62500 {CALLS}",samples)
        r=report(samples,62500000)
        d=summarize([r]*BOOTS)
        self.assertEqual(d["info-version"]["median"],1000)
        self.assertEqual(len(d["info-version"]["samples"]),BOOTS*10)
        with self.assertRaises(ValueError):
            sample("NB SVC info-version 500 1000",samples)

    def test_archived_guest_identity(self):
        with patch("syscall_campaign.subprocess.check_output",return_value="a"*40+"\n"):
            self.assertEqual(source_commit(),"a"*40)
            self.assertEqual(source_commit("b"*40),"b"*40)
        for invalid in ("HEAD","b"*39,"g"*40):
            with self.assertRaises(ValueError):source_commit(invalid)

    def test_bad_guest_results(self):
        for line in ("NB SVC bogus 1 1000","NB SVC info-version 0 1000","NB SVC info-version 1 999"):
            with self.assertRaises(ValueError):
                sample(line,{})
        with self.assertRaises(ValueError):
            report({},62500000)
