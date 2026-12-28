import re
import unittest
from idle_performance import MARK, marker, idle_delta


class IdlePerfTest(unittest.TestCase):
    def test_idle_without_interrupt_keeps_clock(self):
        a=marker(re.search(MARK,b"IDLE WAIT seq=1 counter=10 clock=1 irq=0 waits=0 total_input=0 ctl=0\r\n"))
        b=marker(re.search(MARK,b"IDLE WAKE seq=1 counter=44 clock=4 irq=0 waits=1 total_input=1 ctl=0\r\n"))
        self.assertEqual(idle_delta(a,b,100,True)["clock_ticks"],3)
        with self.assertRaises(AssertionError):
            idle_delta(a,{**b,"irq":1},100,True)
        with self.assertRaises(AssertionError):
            idle_delta(a,{**b,"clock":1},100,True)

    def test_periodic_reference(self):
        a={"seq":1,"counter":0,"clock":0,"irq":0,"waits":0,"total_input":0,"ctl":1}
        b={**a,"counter":40,"clock":4,"irq":4,"waits":5,"total_input":1}
        self.assertEqual(idle_delta(a,b,100,False)["timer_irqs"],4)
        with self.assertRaises(AssertionError):
            idle_delta(a,{**b,"irq":0},100,False)
