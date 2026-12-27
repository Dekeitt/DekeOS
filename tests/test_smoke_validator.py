"""Prueba el oráculo del host con salidas deliberadamente sintéticas."""
import unittest
from boot_smoke import validate

# No es un registro de ejecución; solo un fixture del protocolo esperado.
VALID = b"""NanoOS 0.1 | AArch64 / Zig
CPU: EL1; BSS: OK
NANO_BOOT_OK
VECTORS: VBAR=0x0000000040080800
EXC: BRK slot=4 ESR=0x00000000f2004e41 ELR=0x0000000040081400 FAR=0x0000000000000000 SPSR=0x00000000000003c5
NANO_EXCEPTION_OK
DTB: size=104857 ram_regions=1 reserved_regions=1
PMM: total=8192 reserved=140 free=8052 bitmap=2048 capacity=4096
PMM: probe_pages=8052 restored=8052
NANO_PMM_OK
GICv2: timer INTID=30
TIMER: frequency=62500000 Hz, rate=10 Hz
TIMER: IRQ count=3
NANO_TIMER_OK
"""


class TestValidator(unittest.TestCase):
    def test_valid(self):
        self.assertEqual(validate(VALID.replace(b"\n", b"\r\n")), 3)

    def test_missing_marker(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"NANO_EXCEPTION_OK\n", b""))

    def test_wrong_syndrome(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"f2004e41", b"f2000000"))

    def test_unaligned_table(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"40080800", b"40080804"))

    def test_not_enough_irqs(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"count=3", b"count=2"))

    def test_fatal_after_success(self):
        with self.assertRaises(ValueError):
            validate(VALID + b"FATAL EXCEPTION: unexpected\n")

    def test_pmm_incomplete(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"restored=8052", b"restored=8051"))

    def test_wrong_ram(self):
        with self.assertRaises(ValueError):
            validate(VALID, 64)

    def test_wrong_origin(self):
        with self.assertRaises(ValueError):
            validate(VALID.replace(b"00000000000003c5", b"00000000000003c0"))


if __name__ == "__main__":
    unittest.main()
