from pathlib import Path
import sys
import unittest

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE / "extended"), str(HERE / "historical")]
import instructions
import unix7


def report(command=("qemu", "-icount", "shift=0"), status="measured"):
    names = {row[2] for row in instructions.ROWS} | {row[1] for row in instructions.ROWS if row[1]}
    return {"status": status, "command": list(command),
            "report": {"metrics": {n: {"stats": {"median": 10}} for n in names}}}


class Instructions(unittest.TestCase):
    def test_only_counted_runs(self):
        self.assertEqual(instructions.counted(report())["getpid"], 10)
        for bad in (report(("qemu",)), report(("qemu", "-icount", "shift=7")), report(status="failed")):
            with self.assertRaises(ValueError):
                instructions.counted(bad)

    def test_table_marks_missing_service(self):
        posix = instructions.counted(report())
        v7 = {row[3]: {"median": 1234.4} for row in instructions.ROWS}
        text = instructions.markdown(instructions.table(posix, posix, posix, v7))
        self.assertIn("| Crear un proceso y esperarlo | no existe | 10 | 10 | 1.234 |", text)

    def test_nano_ipc_units(self):
        log = b"NB IPC FREQ 62500000\n" + b"".join(
            b"NB IPC %d %d 810 4\n" % (size, batch) for size in (8, 64) for batch in range(11))
        self.assertEqual(instructions.nano_ipc(log), {"ipc-8": 3240, "ipc-64": 3240})


class UnixV7(unittest.TestCase):
    def clock(self, mark=239, span=1239):
        now, times = 0, []
        for _ in range(unix7.ROUNDS):
            for name, _ in unix7.NAMES:
                times += [now + 5, now + 5 + (mark if name == "nice" else span)]
                now = times[-1]
        return times

    def test_mark_is_subtracted(self):
        mark, metrics = unix7.summarize(self.clock())
        self.assertEqual((mark, metrics["fork-wait"]["median"], metrics["getpid"]["median"]), (239, 1000, 1))

    def test_rejects_bad_series(self):
        good = self.clock()
        for bad in (good[:-1], good[:4] + [good[3]] + good[5:], self.clock(span=239)):
            with self.assertRaises(ValueError):
                unix7.summarize(bad)


if __name__ == "__main__":
    unittest.main()
