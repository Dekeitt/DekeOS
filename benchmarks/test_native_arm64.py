import unittest
from unittest import mock
import native_arm64 as native


def output(flag="true", scale=1):
    rows = [f"NATIVE {name} min_ps={1000*scale} median_ps={2000*scale} rounds=4" for name in native.ROUTINES]
    return "\n".join([f"NATIVE BEGIN mem_asm={flag} hz=1000000000 slots=73", *rows, "NATIVE OK"]) + "\n"


class TestNative(unittest.TestCase):
    def test_parse_and_summary(self):
        rounds = [dict(rt=native.parse(output("false", 3 + i), False), asm=native.parse(output(), True)) for i in range(3)]
        summary = native.summarize(rounds)
        self.assertEqual(summary["rt/copy-64"], dict(median_ns=8, low_ns=6, high_ns=10))
        self.assertEqual(summary["asm/copy-64"]["median_ns"], 2)

    def test_rejects(self):
        good = output()
        for bad in ("", good.replace("NATIVE OK\n", ""), good.replace("true", "false"), good.replace("copy-64", "copy-65"),
                    good.replace("min_ps=1000", "min_ps=0", 1), good.replace("min_ps=1000", "min_ps=9000", 1)):
            with self.subTest(bad=bad[:60]), self.assertRaises(ValueError):
                native.parse(bad, True)

    def test_never_emulates(self):
        with mock.patch("platform.machine", return_value="x86_64"), self.assertRaises(RuntimeError):
            native.host()


if __name__ == "__main__":
    unittest.main()
