"""El oráculo factorial no acepta cambio de backend, cobertura o disco."""
import unittest
from boot_start_performance import compare, VARIANTS


def sample_rows():
    return {variant: dict(scrub_backend=scrub, range_backend=backend, recovered=255,
                         root=0x40001000, tables=7, blocks=3, pages=518,
                         range_checks=3*(8 if backend=="bitmap" else 512),
                         restored_pages=2001, kernel_pages=39, active_pages=1897,
                         captures=9, disk_sha256="same", reads=10, writes=6,
                         flushes=2, frequency=62500000)
            for variant,(scrub,backend) in VARIANTS.items()}


class TestBootStart(unittest.TestCase):
    def test_equal_variants(self):
        compare(sample_rows())

    def test_footprint_accounted(self):
        rows = sample_rows()
        rows["word-bitmap"].update(kernel_pages=40, restored_pages=2000, active_pages=1896)
        compare(rows)
        rows["word-bitmap"]["restored_pages"] += 1
        with self.assertRaises(AssertionError):
            compare(rows)

    def test_regressions(self):
        for key,value in (("range_checks", 25), ("tables", 8), ("recovered", 254),
                          ("disk_sha256", "different"), ("scrub_backend", "memset"),
                          ("root", 0x40127000), ("active_pages", 1896), ("captures", 8)):
            rows = sample_rows()
            rows["word-bitmap"][key] = value
            with self.subTest(key=key), self.assertRaises(AssertionError):
                compare(rows)
