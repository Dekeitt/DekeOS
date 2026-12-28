import unittest
from unittest.mock import patch
from hardware_arm64 import kvm_command,host_identity

class Hardware(unittest.TestCase):
    def test_explicit_cpu(self):
        old=["qemu-system-aarch64","-cpu","cortex-a53","-m","32M"]
        self.assertEqual(kvm_command(old),["qemu-system-aarch64","-cpu","host","-m","32M"])
        self.assertEqual(old[2],"cortex-a53")
        with self.assertRaises(ValueError): kvm_command(old+["-accel","tcg"])
    @patch("hardware_arm64.platform.machine",return_value="x86_64")
    def test_reject_cross_arch(self,_):
        with self.assertRaises(RuntimeError): host_identity()
    @patch("hardware_arm64.platform.machine",return_value="aarch64")
    @patch("hardware_arm64.os.access",return_value=False)
    def test_no_kvm_no_fallback(self,*_):
        with self.assertRaises(RuntimeError): host_identity()
if __name__=="__main__": unittest.main()
