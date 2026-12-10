import contextlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import control

class MacControl(unittest.TestCase):
    def setUp(self):
        self.stack = contextlib.ExitStack(); self.addCleanup(self.stack.close)
        self.state = Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.data = {d: {k: None for k in control.lab.KEYS} for d in control.lab.DOMAINS}
        self.before = json.loads(json.dumps(self.data))
        self.stack.enter_context(patch.object(control.lab, 'STATE', self.state))
        self.stack.enter_context(patch.object(control.lab, 'snapshot', side_effect=lambda: json.loads(json.dumps(self.data))))
        self.save = self.stack.enter_context(patch.object(control.lab, 'save_backup', side_effect=lambda data: (self.state/'original.json').write_text(json.dumps(data))))
        self.stack.enter_context(patch.object(control.lab, 'read_backup', side_effect=lambda: json.loads((self.state/'original.json').read_text())))
        self.pref = self.stack.enter_context(patch.object(control.lab, 'preference', side_effect=self.write))
        self.restore = self.stack.enter_context(patch.object(control.lab, 'restore', side_effect=lambda data: setattr(self, 'data', data)))
        self.restart = self.stack.enter_context(patch.object(control.lab, 'restart_location'))

    def write(self, domain, operation, key, value):
        self.data[domain][key] = value

    def test_sjsu_preserves_backup_and_does_not_restart(self):
        message = control.prepare(37.3352, -121.8811)
        self.assertIn('Restart', message)
        self.assertEqual(json.loads((self.state/'original.json').read_text()), self.before)
        self.assertEqual(self.data[control.lab.DOMAINS[0]][control.lab.KEYS[0]], 37.3352)
        self.restart.assert_not_called()

    def test_repeated_teleport_keeps_first_backup(self):
        control.prepare(37.3352, -121.8811)
        control.prepare(37.3353, -121.8812)
        self.assertEqual(self.save.call_count, 1)
        self.assertEqual(json.loads((self.state/'original.json').read_text()), self.before)

    def test_partial_write_rolls_back_and_keeps_backup(self):
        calls = 0
        def fail(domain, operation, key, value):
            nonlocal calls
            calls += 1
            if calls == 3: raise RuntimeError('write denied')
            self.write(domain, operation, key, value)
        self.pref.side_effect = fail
        with self.assertRaisesRegex(RuntimeError, 'write denied'): control.prepare(37.3352, -121.8811)
        self.assertEqual(self.data, self.before)
        self.assertTrue((self.state/'original.json').exists())

    def test_cannot_teleport_during_restore(self):
        (self.state/'recovery-boot.txt').touch()
        with self.assertRaises(RuntimeError): control.prepare(37.3352, -121.8811)
        self.pref.assert_not_called()

    def test_invalid_coordinates_never_write(self):
        for lat, lon in [(91, 0), (0, -181), (float('nan'),0)]:
            with self.assertRaises(ValueError): control.prepare(lat, lon)
        self.save.assert_not_called(); self.pref.assert_not_called()
