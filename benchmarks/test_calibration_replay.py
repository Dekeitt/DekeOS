import copy
import json
from pathlib import Path
import unittest
from calibration_replay import plan,replay_order
class Replay(unittest.TestCase):
    def setUp(self):self.d=json.loads((Path(__file__).parent/'calibration/compute-reference.json').read_text())
    def test_manifest(self):
        rows=plan(self.d);self.assertEqual(len(replay_order(rows)),10);self.assertEqual(replay_order(rows)[1]['role'],'holdout');self.assertEqual(len({r['sha'] for r in rows}),10)
    def test_bad_manifest(self):
        for change in ('dup','role','badsha'):
            d=copy.deepcopy(self.d)
            if change=='dup':d['commits'][1]['sha']=d['commits'][0]['sha']
            elif change=='role':d['commits'][0]['role']='holdout'
            else:d['commits'][0]['sha']='HEAD'
            with self.assertRaises(ValueError):plan(d)
