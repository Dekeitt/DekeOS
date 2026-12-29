"""El recorte del DTB conserva sus bloques y rechaza cabeceras incoherentes."""
import struct
import unittest

from compact_dtb import compact


def blob(total=4096, strings=100, size=20):
    header = struct.pack(">10I", 0xd00dfeed, total, 56, strings, 40, 17, 16, 0, size, 44)
    return (header + bytes(i % 256 for i in range(40, strings+size))).ljust(total, b"\0")


class TestCompact(unittest.TestCase):
    def test_only_padding_and_size_change(self):
        source = blob()
        result = compact(source)
        self.assertEqual(len(result), 120)
        self.assertEqual(struct.unpack_from(">I", result, 4)[0], 120)
        self.assertEqual((result[:4], result[8:]), (source[:4], source[8:120]))
        self.assertEqual(compact(result), result)

    def test_rejected(self):
        for bad in (b"\0"*4096, blob()[:4000], blob(strings=4090), blob()[:20]+b"\0\0\0\x10"+blob()[24:]):
            with self.assertRaises(ValueError):
                compact(bad)


if __name__ == "__main__":
    unittest.main()
