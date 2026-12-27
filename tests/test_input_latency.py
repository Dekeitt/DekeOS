import unittest
from input_latency import distribution


class InputLatencyTest(unittest.TestCase):
    def test_summary_nearest_rank(self):
        result=distribution(list(range(1,21)))
        self.assertEqual((result['n'], result['median'], result['p95'], result['max']), (20,10.5,19,20))
        self.assertEqual(result['samples'], list(range(1,21)))

    def test_invalid(self):
        for values in ([], [-1], [float('nan')], [float('inf')]):
            with self.assertRaises(ValueError): distribution(values)
