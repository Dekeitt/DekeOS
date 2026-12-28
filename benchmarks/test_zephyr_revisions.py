import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zephyr.revisions import read_revisions

class ZephyrRevisionsTest(unittest.TestCase):
    def test_manifest_alias_and_inactive_module(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)
            (root/"zephyr"/".git").mkdir(parents=True)
            rows=f"manifest\t{root/'zephyr'}\tHEAD\noptional\t{root/'optional'}\tdeadbeef\n"
            with patch("zephyr.revisions.subprocess.check_output",side_effect=["abc\n",rows,"abc\n"]):
                projects=read_revisions(root)
            self.assertEqual(projects[0]["actual"],"abc")
            self.assertIsNone(projects[1]["actual"])
