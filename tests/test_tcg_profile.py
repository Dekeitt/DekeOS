import unittest

from tcg_profile import attribute


class TestProfile(unittest.TestCase):
    def test_attribute(self):
        symbols = [(0x40100000, "a"), (0x40100100, "b")]
        rows = [(0x40000000, 1), (0x40100000, 2), (0x401000FC, 3), (0x40100100, 5), (0xFFFFFFFFFE000010, 7)]
        self.assertEqual(attribute(rows, symbols), {"firmware": 1, "a": 5, "b": 5, "EL0": 7})

    def test_stripped(self):
        self.assertEqual(attribute([(0x40100000, 4)], []), {"kernel (sin símbolos)": 4})


if __name__ == "__main__":
    unittest.main()
