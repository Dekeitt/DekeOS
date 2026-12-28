import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
from subprocess import CompletedProcess
from test_collect import fixture
from private_campaign import command,summary,guest
from collect import CHECKSUM
class Private(unittest.TestCase):
    def test_command(self):
        self.assertIn('if=floppy,file=private.img,format=raw',command('wall'))
        self.assertIn('shift=0,sleep=off',command('icount'))
        self.assertNotIn('-icount',command('wall'))
        self.assertIn('none',command('wall'))
    def test_private_copy(self):
        with TemporaryDirectory() as tmp:
            root=Path(tmp);image=root/'original.img';image.write_bytes(b'original');app=root/'app';app.write_bytes(b'app')
            def run(args,**kw):
                work=Path(kw['cwd']);self.assertEqual((work/'private.img').read_bytes(),b'original')
                if args[0]=='mdir':return CompletedProcess(args,0,b'::/OS\n',b'')
                if args[0]=='mcopy' and args[-1]=='result.bin':(work/'result.bin').write_bytes(fixture())
                return CompletedProcess(args,0,b'',b'')
            with patch('private_campaign.subprocess.run',side_effect=run):
                self.assertEqual(guest(image,app,'wall',root/'work')['ticks'],list(range(2,12)))
            self.assertEqual(image.read_bytes(),b'original')
    def test_pairs(self):
        rows=[dict(order=['bare','menuet'] if i%2==0 else ['menuet','bare'],reports=dict(bare=dict(samples_ticks=[100]*10,checksum=CHECKSUM),menuet=dict(ticks=[110]*10,checksum=CHECKSUM,cpl=3))) for i in range(6)]
        self.assertAlmostEqual(summary(rows)['median_paired_time_ratio'],1.1)
        rows[1]['order']=['bare','menuet']
        with self.assertRaises(ValueError):summary(rows)
