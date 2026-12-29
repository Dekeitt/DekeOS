import unittest
from production_campaign import schedule, summarize, validate_disk, MODES


class ProductionCampaignTests(unittest.TestCase):
    def rounds(self):
        return [dict(memory_mib=memory, pair=index, order=list(order),
                     results={mode: dict(first_frame_ms=100 if mode == "ReleaseSmall" else 80,
                                         first_frame_cpu_ms=40, session_ms=200,
                                         session_cpu_ms=100, captures=9)
                              for mode in order})
                for memory, index, order in schedule(2)]

    def test_schedule(self):
        plan = list(schedule(6))
        self.assertEqual(len(plan), 12)
        for memory in (8, 32):
            self.assertEqual([o for m, i, o in plan if m == memory and o == MODES],
                             [MODES]*3)
        for invalid in (0, 1, 3, -2, True):
            with self.assertRaises(ValueError):
                list(schedule(invalid))

    def test_distributions_and_pairs(self):
        result = summarize(self.rounds(), 2)
        self.assertEqual(result["metrics"]["8/ReleaseSmall/first_frame_ms"]["samples"], [100, 100])
        self.assertEqual(result["paired_time_ratios"]["32/ReleaseFast_over_ReleaseSmall/first_frame_ms"]["median"], .8)

    def test_reject_incomplete(self):
        rows = self.rounds()
        with self.assertRaises(ValueError):
            summarize(rows[:-1], 2)
        rows[0]["results"]["ReleaseFast"]["captures"] = 8
        with self.assertRaises(ValueError):
            summarize(rows, 2)

    def test_disk(self):
        original = bytes(1024)
        actual = bytearray(original)
        actual[512:516] = b"note"
        self.assertEqual(len(validate_disk(original, actual, 1, b"note")), 64)
        actual[0] = 1
        with self.assertRaises(ValueError):
            validate_disk(original, actual, 1, b"note")
