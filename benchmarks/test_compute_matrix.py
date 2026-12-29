import unittest
from collections import Counter
from compute_matrix import orders, summarize, SYSTEMS, EXPECTED

class ComputeMatrixTest(unittest.TestCase):
    def test_balance(self):
        modes = ["bare", "bare-mmu", "nano"]
        sequence = orders(modes, 2)
        self.assertEqual(len(sequence), 12)
        for position in range(3):
            self.assertEqual(Counter(x[position] for x in sequence), dict.fromkeys(modes, 4))
        for bad in (["bare"], ["bare", "bare"], modes + ["zephyr"]):
            with self.assertRaises(ValueError):
                orders(bad, 2)

    def test_ratios_and_validation(self):
        modes = ["bare-mmu", "nano"]
        reports = {m: dict(system=SYSTEMS[m], iterations=100000, checksum=EXPECTED,
                           frequency=62500000, samples_ticks=[100+25*i]*10) for i,m in enumerate(modes)}
        round = dict(order=modes, reports=reports)
        summary = summarize([round], modes)
        self.assertEqual(summary["ratios"]["nano"]["median"], 1.25)
        reports["nano"]["frequency"] = 1
        with self.assertRaises(ValueError):
            summarize([round], modes)
        reports["nano"]["frequency"] = 62500000
        reports["nano"]["checksum"] = 0
        with self.assertRaises(ValueError):
            summarize([round], modes)

    def test_direct_ratio_is_not_ratio_of_reference_medians(self):
        modes = ["bare", "nano", "threadx"]
        rounds = []
        for times in [(100, 100, 200), (100, 200, 300), (100, 300, 100)]:
            reports = {m: dict(system=SYSTEMS[m], iterations=100000, checksum=EXPECTED,
                               frequency=1000000, samples_ticks=[t]*10)
                       for m, t in zip(modes, times)}
            rounds.append(dict(order=modes, reports=reports))
        summary = summarize(rounds, modes)
        direct = summary["pairwise_time_ratios"]["threadx/nano"]
        self.assertEqual(direct["samples"], [2, 1.5, 1/3])
        self.assertEqual(direct["median"], 1.5)
        self.assertEqual(summary["ratios"]["threadx"]["median"] /
                         summary["ratios"]["nano"]["median"], 1)
        self.assertEqual(summary["aggregate_us"]["nano"]["median"], 200)

    def test_quality_detects_between_boot_variation_without_dropping_data(self):
        modes = ["bare", "nano"]
        rounds = []
        for a, b in [(100, 100), (100, 400), (100, 100), (100, 400)]:
            reports = {mode: dict(system=SYSTEMS[mode], iterations=100000, checksum=EXPECTED,
                                  frequency=1000000, samples_ticks=[t]*10)
                       for mode, t in zip(modes, (a, b))}
            rounds.append(dict(order=modes, reports=reports))
        summary = summarize(rounds, modes)
        self.assertEqual(summary["timing_quality"]["unstable_profiles"], ["nano"])
        self.assertEqual(summary["timing_quality"]["boot_median_max_over_min"]["nano"], 4)
        self.assertTrue(summary["timing_quality"]["ranking_caution"])
        self.assertEqual(len(summary["aggregate_us"]["nano"]["samples"]), 40)
