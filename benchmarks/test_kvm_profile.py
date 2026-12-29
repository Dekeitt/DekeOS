import unittest
from unittest.mock import patch
import kvm_profile as K


def stat(changes=None):
    rows = {event: f"{100 + i},,{event},5000,100.00,," for i, event in enumerate(K.EVENTS.values())}
    rows.update(changes or {})
    return "# started on hoy\n\n" + "\n".join(r for r in rows.values() if r) + "\n"


class KvmProfile(unittest.TestCase):
    def test_explicit_kvm(self):
        cmd = K.guest_command(["qemu-system-aarch64", "-cpu", "cortex-a53", "-m", "32M"])
        self.assertEqual(cmd, ["qemu-system-aarch64", "-accel", "kvm", "-cpu", "host", "-m", "32M"])

    def test_samples_are_attributed(self):
        rows = K.parse_samples("        40100010 \n        40100010 \n        40100204\n fffffffffe000040\n")
        self.assertEqual(rows, [(0x40100010, 2), (0x40100204, 1), (0xfffffffffe000040, 1)])
        total = K.attribute(rows, [(0x40100000, "a"), (0x40100200, "b")])
        self.assertEqual(total, {"a": 2, "b": 1, "EL0": 1})
        with self.assertRaises(ValueError):
            K.parse_samples("\n")

    def test_counters(self):
        report = K.parse_counters(stat({"r34:G": "<not supported>,,r34:G,0,100.00,,", "r10:G": "7,,r10:G,2500,50.00,,"}))
        self.assertEqual(report["cycles"], dict(value=100, running_percent=100.0))
        self.assertIsNone(report["dtlb_walk"]["value"])
        self.assertEqual(report["branch_mispredict"], dict(value=7, running_percent=50.0))
        with self.assertRaises(ValueError):
            K.parse_counters(stat({"r05:G": None}))
        with self.assertRaises(ValueError):
            K.parse_counters(stat({"cycles:G": "<not counted>,,cycles:G,0,0.00,,"}))

    @patch("hardware_arm64.platform.machine", return_value="x86_64")
    def test_never_falls_back(self, _):
        with patch("sys.argv", ["kvm_profile.py", "k.elf", "--output", "o.json"]), self.assertRaises(RuntimeError):
            K.main()

    def test_command_is_restored_after_failure(self):
        original = K.persistent_smoke.command
        with patch.object(K, "make"), patch.object(K.persistent_smoke, "session", side_effect=RuntimeError):
            with self.assertRaises(RuntimeError):
                K.session("k", 32, "i", ["perf"])
        self.assertIs(K.persistent_smoke.command, original)


if __name__ == "__main__":
    unittest.main()
