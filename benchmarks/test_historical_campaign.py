import io
import sys
import tempfile
import unittest
from pathlib import Path
import zipfile

sys.path.insert(0, str(Path(__file__).parent / "historical"))
import campaign


class HistoricalCampaignTests(unittest.TestCase):
    def test_oracle(self):
        x = 1
        for _ in range(1000000):
            x = (x*13+17)&1023
        s = 1
        for r in range(127):
            a = [(i+r)&1023 for i in range(256)]
            for value in a:
                s = (s*3+value)&1023
        self.assertEqual({"CPU":x,"MEM":s,"FILE":512}, campaign.EXPECTED)

    def simulate(self, text):
        log = io.StringIO()
        with campaign.spawn([sys.executable,"-c",f"print({text!r},end='')"],log) as job:
            return campaign.capture_work(job, clock=iter((1,5,10,20,30,40)).__next__)

    @unittest.skipIf(campaign.pexpect is None, "optional pexpect not installed")
    def test_valid_markers(self):
        report = self.simulate("HIST BEGIN CPU\nHIST CPU 449\nHIST BEGIN MEM\nHIST MEM 385\nHIST BEGIN FILE\nHIST FILE 512\n")
        self.assertEqual(report["CPU"]["host_marker_ns"], 4)
        self.assertEqual(report["MEM"]["checksum"], 385)

    @unittest.skipIf(campaign.pexpect is None, "optional pexpect not installed")
    def test_v6_carriage_return_before_marker(self):
        report = self.simulate("\rHIST BEGIN CPU\n\rHIST CPU 449\n\rHIST BEGIN MEM\n\rHIST MEM 385\n\rHIST BEGIN FILE\n\rHIST FILE 512\n")
        self.assertEqual(report["FILE"]["checksum"],512)

    @unittest.skipIf(campaign.pexpect is None, "optional pexpect not installed")
    def test_bad_checksum(self):
        with self.assertRaises(ValueError):
            self.simulate("HIST BEGIN CPU\nHIST CPU 448\n")

    @unittest.skipIf(campaign.pexpect is None, "optional pexpect not installed")
    def test_echo_not_accepted(self):
        with self.assertRaises(campaign.pexpect.EOF):
            self.simulate("echo HIST BEGIN CPU\nHIST CPU 449\n")

    @unittest.skipIf(campaign.pexpect is None, "optional pexpect not installed")
    def test_missing_result(self):
        with self.assertRaises(campaign.pexpect.EOF):
            self.simulate("HIST BEGIN CPU\nHIST CPU 449\nHIST BEGIN MEM\n")

    def test_statistics(self):
        self.assertEqual(campaign.stats([1,2,100])["p95"],100)
        self.assertEqual(campaign.stats([1,2,100])["median"],2)
        for invalid in ([],[-1],[float("nan")],[float("inf")]):
            with self.assertRaises(ValueError):
                campaign.stats(invalid)

    def test_extract_allowlist(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            with zipfile.ZipFile(d/"source.zip","w") as archive:
                for name in campaign.UNIX_NAMES:
                    archive.writestr("kit/"+name,b"disk")
                archive.writestr("../../unexpected",b"bad")
            campaign.extract_unix(d/"source.zip",d)
            self.assertEqual((d/campaign.UNIX_NAMES[0]).read_bytes(), b"disk")
            self.assertFalse((d/"unexpected").exists())

    def test_extract_rejects_missing(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            with zipfile.ZipFile(d/"source.zip","w"):
                pass
            with self.assertRaises(ValueError):
                campaign.extract_unix(d/"source.zip",d)

    def test_warmup_and_missing_metric(self):
        samples = [{"boot_to_shell_ns":5,"command_roundtrip_ns":100},
                   {"command_roundtrip_ns":1},{"command_roundtrip_ns":2}]
        metrics = campaign.summarize(samples)
        self.assertEqual(metrics["boot_to_shell_ns"]["count"],1)
        self.assertEqual(metrics["command_roundtrip_ns"]["max"],2)
        self.assertNotIn("CPU_host_marker_ns",metrics)


if __name__ == "__main__":
    unittest.main()
