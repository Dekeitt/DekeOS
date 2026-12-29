import unittest
from persistent_smoke import phases, FULL_NOTE
from gfx_smoke import WIDTH, HEIGHT

class PersistentOracleTest(unittest.TestCase):
    def test_frames(self):
        for mode, count in (("write",9),("reboot",6),("readonly",7),("lines",12),("full",23)):
            frames=list(phases(mode))
            self.assertEqual(len(frames),count)
            self.assertEqual(len({data for _,data in frames}),count)
            self.assertTrue(all(len(data)==WIDTH*HEIGHT*3 for _,data in frames))
        self.assertEqual(len(FULL_NOTE),4000)
