import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('locsim', Path(__file__).with_name('app.py'))
a = importlib.util.module_from_spec(spec)
spec.loader.exec_module(a)

class LocSimTests(unittest.TestCase):
    def setUp(self):
        a.app.testing = True
        self.client = a.app.test_client()
        a.PREVIEWS.clear()
        self.payload = dict(points=[[37, -122], [37.001, -122]], speed=3, jitter=0, drift=0, snap=False, real=False, travel='run')

    def test_long_route_rejected_instead_of_teleporting(self):
        with self.assertRaisesRegex(ValueError, '20,000'):
            a.build([[0, 0], [0, 1]], vmax=1)

    def test_preview_never_starts_device_and_play_uses_exact_track(self):
        with patch.object(a, 'start') as start, patch.object(a, 'remember'):
            response = self.client.post('/route/preview', json=self.payload)
            self.assertEqual(response.status_code, 200)
            data = response.json
            start.assert_not_called()
            self.assertGreater(data['meters'], 100)
            track = a.PREVIEWS[data['token']][3]
            self.assertTrue(self.client.post('/route', json={'preview': data['token']}).json['ok'])
            self.assertIs(start.call_args.args[0], track)

    def test_invalid_preview_and_coordinates(self):
        self.assertEqual(self.client.post('/route', json={'preview': 'missing'}).status_code, 400)
        self.assertEqual(self.client.post('/go', json={'lat': 100, 'lng': 0}).status_code, 400)
        self.assertEqual(self.client.post('/go', json={'lat': 'nan', 'lng': 0}).status_code, 400)

    def test_preview_failure_and_expiration(self):
        with patch.object(a, 'snap', return_value=(self.payload['points'], False)):
            self.payload['snap'] = True
            data = self.client.post('/route/preview', json=self.payload).json
            self.assertTrue(data['snapfail'])
            entry = a.PREVIEWS[data['token']]
            a.PREVIEWS[data['token']] = (entry[0] - 1801, *entry[1:])
            self.assertEqual(self.client.post('/route', json={'preview': data['token']}).status_code, 400)

    def test_failed_process_cleans_gpx(self):
        with patch.object(a.subprocess, 'Popen', side_effect=FileNotFoundError('missing executable')):
            with self.assertRaises(RuntimeError): a.play([(37, -122)])
        self.assertIsNone(a.S['gpx'])
        self.assertTrue(a.S['error'])

    def test_pause_resume_seek_and_clock(self):
        with patch.object(a, 'play') as play, patch.object(a.time, 'monotonic', return_value=100):
            a.S.update(mode='route', full=[(37, -122)] * 20, nmove=10, idx=0, t0=95, paused=False)
            self.assertTrue(self.client.post('/pause').json['ok'])
            self.assertEqual(a.S['idx'], 5)
            self.assertTrue(self.client.post('/seek', json={'i': 8}).json['ok'])
            self.assertTrue(self.client.post('/resume').json['ok'])
            self.assertEqual(len(play.call_args.args[0]), 12)
            self.assertEqual(a.cur(), 8)

    def test_clear_failure_preserves_error_and_mode(self):
        with patch.object(a, 'stop'), patch.object(a.subprocess, 'run') as run:
            run.return_value.returncode = 1
            run.return_value.stderr = 'device locked'
            a.S['mode'] = 'hold'
            response = self.client.post('/clear')
            self.assertFalse(response.json['ok'])
            self.assertIn('Unlock', response.json['msg'])
            self.assertEqual(a.S['mode'], 'hold')

    def test_atomic_storage_and_route_settings(self):
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, 'routes.json')
            with patch.object(a, 'RSTORE', path):
                a.remember(self.payload)
                saved = a.load_routes()['recent'][0]
                self.assertEqual(saved['travel'], 'run')
                self.assertEqual(saved['drift'], 0)
                self.assertEqual(os.listdir(directory), ['routes.json'])

    def test_cross_origin_mutation_rejected(self):
        self.assertEqual(self.client.post('/clear', headers={'Origin': 'https://example.com'}).status_code, 403)

if __name__ == '__main__': unittest.main()
