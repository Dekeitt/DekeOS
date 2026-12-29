import copy
from pathlib import Path
import sys
import unittest
import tempfile
import zipfile
from unittest import mock
sys.path.insert(0,str(Path(__file__).parent/"extended"))
import report
import ram_sweep
import legacy_report
import freebsd_seed
import prepare_freedos

SHA="1"*40

def fixture(profile="posix-v1"):
    defs,n,unit,fair=report.PROFILES[profile]
    lines=[f"NB2 START {profile} {n} 1"]
    for name,(ops,proof) in defs.items():
        lines.extend(f"NB2 S {name} {k} {ops} 1000 {proof}" for k in range(n))
    if fair:
        for workers in (1,2,4,8):
            for i in range(3):
                lines.append(f"NB2 F {workers} {i} 200000000 "+" ".join(["256"]*workers))
    lines.append(f"NB2 DONE {profile}")
    return lines

class ExtendedTests(unittest.TestCase):
    def test_freebsd_seed_cloud_config(self):
        with tempfile.TemporaryDirectory() as d:
            out=Path(d)
            freebsd_seed.make_seed(out)
            text=(out/"user-data").read_text()
            self.assertTrue(text.startswith("#cloud-config\nruncmd:\n  - |\n"))
            script="\n".join(line[4:] for line in text.splitlines()[3:])+"\n"
            source=Path(freebsd_seed.__file__).with_name("posix.c").read_text()
            self.assertIn("cat >posix.c <<'NANOBENCH_C_EOF'\n"+source+"NANOBENCH_C_EOF\n",script)
            self.assertIn('echo "NBGUEST DONE $status"',script)

    def test_freedos_nested_shell(self):
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)
            boot=bytearray(1440*1024)
            boot[510:512]=b"\x55\xaa"
            archive=path/"floppy.zip"
            with zipfile.ZipFile(archive,"w") as z:
                z.writestr("144m/x86BOOT.img",boot)
            with mock.patch.object(prepare_freedos,"has_file",side_effect=lambda image,name: name in ("KERNEL.SYS","FREEDOS/BIN/COMMAND.COM")), mock.patch.object(prepare_freedos.subprocess,"run") as run:
                self.assertEqual(prepare_freedos.prepare(archive,path/"result.img"),"144m/x86BOOT.img")
                calls=[call.args[0] for call in run.call_args_list]
                self.assertIn("::FREEDOS/BIN/COMMAND.COM",calls[0])
                self.assertIn("::COMMAND.COM",calls[1])
                self.assertIn("::FDCONFIG.SYS",calls[2])
                self.assertIn("::FDAUTO.BAT",calls[3])

    def test_all_profiles(self):
        for profile in report.PROFILES:
            r=report.parse("\n".join(fixture(profile)),profile)
            self.assertEqual(len(r["metrics"]),len(report.PROFILES[profile][0]))
            for m in r["metrics"].values():self.assertEqual(m["stats"]["count"],31)
    def test_duplicate(self):
        rows=fixture();rows.insert(3,rows[2])
        with self.assertRaises(ValueError):report.parse("\n".join(rows),"posix-v1")
    def test_wrong_checksum(self):
        rows=fixture();rows=[x.replace(" 449"," 448") if x.startswith("NB2 S cpu ") else x for x in rows]
        with self.assertRaises(ValueError):report.parse("\n".join(rows),"posix-v1")
    def test_missing_and_trailing(self):
        for rows in (fixture()[:-1],fixture()[0:1]+fixture()[2:],fixture()+[fixture()[1]]):
            with self.assertRaises(ValueError):report.parse("\n".join(rows),"posix-v1")
    def test_invalid_fairness(self):
        rows=[x.replace("200000000 256","200000000 257") if x.startswith("NB2 F") else x for x in fixture()]
        with self.assertRaises(ValueError):report.parse("\n".join(rows),"posix-v1")
    def test_allowed_na(self):
        rows=[x for x in fixture() if not x.startswith("NB2 S fault-isolation ")]
        rows.insert(-1,"NB2 NA fault-isolation no-dev-zero")
        self.assertEqual(report.parse("\n".join(rows),"posix-v1")["unavailable"],{"fault-isolation":"no-dev-zero"})
        rows.insert(-1,"NB2 NA cpu unsupported")
        with self.assertRaises(ValueError):report.parse("\n".join(rows),"posix-v1")
    def test_no_tick_efficiency(self):
        r=report.assemble("\n".join(fixture("xv6-v1")),"xv6-v1","xv6",SHA,"test",128)
        self.assertNotIn("efficiency",r)
    def test_configured_ram_efficiency(self):
        r=report.assemble("\n".join(fixture()),"posix-v1","test",SHA,"test",512)
        self.assertAlmostEqual(r["efficiency"]["cpu_iterations_per_second_per_configured_KiB"],1e12/(512*1024))
        self.assertIn("Configured",r["efficiency"]["note"])
    def test_resolution_zero(self):
        rows=[x.replace(" 1000 449"," 0 449") if x.startswith("NB2 S cpu ") else x for x in fixture()]
        r=report.assemble("\n".join(rows),"posix-v1","test",SHA,"test",512)
        self.assertNotIn("efficiency",r)
        self.assertEqual(r["metrics"]["cpu"]["zero_or_below_resolution_batches"],31)
    def test_sweep(self):
        r=ram_sweep.summarize([{"configured_guest_ram_mib":128,"status":"failed"},
                               {"configured_guest_ram_mib":512,"status":"measured"},
                               {"configured_guest_ram_mib":256,"status":"measured"}])
        self.assertEqual(r["minimum_successful_tested_mib"],256)
        with self.assertRaises(ValueError):ram_sweep.summarize([{"configured_guest_ram_mib":0,"status":"measured"}])
    def test_import_only(self):
        text="NBLEG START legacy-v1\nNBLEG CPU 449\nNBLEG MEM 385\nNBLEG FILE 512\nNBLEG DONE legacy-v1\n"
        self.assertIsNone(legacy_report.parse(text,"legacy-v1")["timings"])
        with self.assertRaises(ValueError):legacy_report.parse(text.replace("449","448"),"legacy-v1")
        with self.assertRaises(ValueError):legacy_report.parse(text,"oberon-v1")
    def test_missing_fairness(self):
        rows=[x for x in fixture() if not x.startswith("NB2 F 8 ")]
        with self.assertRaises(ValueError):report.parse("\n".join(rows),"posix-v1")
if __name__=="__main__":unittest.main()
