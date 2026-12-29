"""El frame de excepción guarda solo q0-q3: nadie más puede usar q4-q31."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
REGISTER = re.compile(r"(?<![\w.#])[bhsdqv]([12]?\d|3[01])(?:\.\w+)?(?![\w:])")
# fp.S los cambia entre contextos; los otros dos cargan un contexto inicial o de prueba.
ALLOWED = {"fp.S", "user_probe.S", "scheduler_probe.S"}
# La sonda de arranque escribe v31 para ver que una excepción no lo altera.
PROBES = {"cpu.S": [31]}


def high_registers(text):
    code = re.sub(r"/\*.*?\*/|//[^\n]*", "", text, flags=re.S)
    return sorted({int(n) for n in REGISTER.findall(code) if int(n) > 3})


class KernelSimd(unittest.TestCase):
    def test_scanner(self):
        self.assertEqual(high_registers("stp q8, q9, [sp,#96]\n fmov d31, xzr\n dup v4.2d,x1"), [4, 8, 9, 31])
        self.assertEqual(high_registers("ldp q0,q3,[x9] // q8\n/* v9 */ cmp x4,#16\n tbz x1,#4,4f\n b 9f"), [])

    def test_assembly(self):
        for path in (ROOT / "src").rglob("*.S"):
            if path.name not in ALLOWED:
                self.assertEqual(high_registers(path.read_text()), PROBES.get(path.name, []), path.name)

    def test_compiler_cannot_emit_simd(self):
        build = (ROOT / "build.zig").read_text()
        self.assertRegex(build, r"cpu_features_sub = [^;]*\.fp_armv8[^;]*\.neon")
        self.assertIn("const target = b.resolveTargetQuery(kernel_query)", build)


if __name__ == "__main__":
    unittest.main()
