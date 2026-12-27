import re
import unittest
from gpu_performance import GPU, FRAME, parse_metrics, summarize


class GpuMetricsTest(unittest.TestCase):
    def row(self,gpu,frame):
        return parse_metrics(re.search(GPU,gpu),re.search(FRAME,frame),1000)
    def test_exact_regions_and_ticks(self):
        g=b"GPU FRAME seq=2 batches=1 draws=4 fill_pixels=9 raster_ticks=1 transfer_ticks=2 flush_ticks=3 commands=3 bytes=32 flush_pixels=24 regions=0,0,2,2;4,2,2,2\r\n"
        f=b"APPS: frame=2 rect=0,0,6,4 bytes=32\r\n"
        row=self.row(g,f); self.assertEqual(row['bytes'],32); self.assertEqual(row['transfer_ms'],2)
        row['workload']='focus'; self.assertEqual(summarize({'samples':[row]})['focus']['split_frames'],1)
        with self.assertRaises(AssertionError): self.row(g.replace(b'bytes=32',b'bytes=36'),f)
        with self.assertRaises(AssertionError): self.row(g.replace(b'4,2,2,2',b'1,1,2,2'),f)
