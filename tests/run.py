"""Lanza cada prueba en su propio proceso, varias a la vez: python3 tests/run.py [N]"""
import concurrent.futures
import os
from pathlib import Path
import subprocess
import sys
import time
import unittest

sys.path.insert(0, str(Path(__file__).parent))
import test_dekeos


def names(suite):
    for t in suite:
        if isinstance(t, unittest.TestSuite):
            yield from names(t)
        else:
            yield t.id().removeprefix("test_dekeos.")


def run(name):
    start = time.monotonic()
    p = subprocess.run([sys.executable, test_dekeos.__file__, name], capture_output=True, text=True)
    return name, p.returncode, p.stderr, time.monotonic() - start


todo = list(names(unittest.defaultTestLoader.loadTestsFromModule(test_dekeos)))
failed = 0
with concurrent.futures.ThreadPoolExecutor(int(sys.argv[1]) if len(sys.argv) > 1 else os.cpu_count() or 2) as pool:
    for name, code, output, seconds in pool.map(run, todo):
        print("bien " if code == 0 else "FALLO", f"{seconds:5.1f} s  {name}")
        if code:
            failed += 1
            print(output)
print(f"{len(todo) - failed} de {len(todo)} pruebas pasan")
sys.exit(failed != 0)
