import unittest
from performance import metrics

class PerformanceTest(unittest.TestCase):
    def fixture(self):
        rows = [b"BENCH freq=1000000 mounts=32 reads=128"]
        for i in range(9):
            for cache in (0,1):
                rows.append(f"BENCH sample={i} cache={cache} mount_ticks={32*(10-cache)} mount_io={32*(4 if cache else 14)} read_ticks={128*(8-cache)} read_io={128*(2 if cache else 6)}".encode())
        return b"\n".join(rows)
    def test_summary(self):
        result = metrics(self.fixture())
        self.assertEqual(result["uncached"]["mount_us"]["median"],10)
        self.assertEqual(result["cached"]["read_700b_us"]["median"],7)
        self.assertEqual(result["cached"]["read_sectors"],2)
    def test_invalid_and_missing_samples(self):
        with self.assertRaises(AssertionError):
            metrics(self.fixture().replace(b"mount_io=448",b"mount_io=447",1))
        with self.assertRaises(AssertionError):
            metrics(self.fixture().rsplit(b"\n",1)[0])
