import unittest
from run import parse,summarize,RTT,IRQ
def fixture():
    return ("NB LAT FREQ 1000000\n"+"".join(f"NB LAT RTT {i} 3\n" for i in range(RTT))+"".join(f"NB LAT IRQ {i} {(i+1)*100001} 4\n" for i in range(IRQ))+"NB LAT DONE 129\n").encode()
class Protocol(unittest.TestCase):
    def test_summary(self):
        r=summarize([parse(fixture())]);self.assertEqual(r["semaphore_roundtrip_us"]["median"],3);self.assertEqual(r["absolute_period_error_us"]["max"],1);self.assertEqual(len(r["timer_service_to_thread_us"]["samples"]),20)
    def test_missing(self):
        with self.assertRaises(ValueError): parse(fixture()[:-20])
    def test_bad_order(self):
        with self.assertRaises(ValueError): parse(fixture().replace(b"RTT 0 3",b"RTT 1 3",1))
if __name__=="__main__": unittest.main()
