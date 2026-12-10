import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('export_pairing.py')

class ExportTests(unittest.TestCase):
    def run_export(self, source, output):
        return subprocess.run([sys.executable, str(SCRIPT), str(source), str(output), '--host-id', 'test-host'], capture_output=True, text=True)

    def test_exports_without_printing_credentials_and_refuses_overwrite(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory)/'remote.plist'; output = Path(directory)/'export.mobiledevicepairing'
            source.write_bytes(plistlib.dumps(dict(private_key=b'A'*32, public_key=b'B'*32, host_identifier='original-host')))
            first = self.run_export(source, output)
            self.assertEqual(first.returncode, 0, first.stderr)
            self.assertNotIn('AAAA', first.stdout)
            self.assertEqual(plistlib.loads(output.read_bytes())['identifier'], 'original-host')
            self.assertEqual(output.stat().st_mode & 0o777, 0o600)
            original = output.read_bytes()
            self.assertNotEqual(self.run_export(source, output).returncode, 0)
            self.assertEqual(output.read_bytes(), original)

    def test_usb_pairing_never_creates_export(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory)/'usb.plist'; output = Path(directory)/'export.mobiledevicepairing'
            source.write_bytes(plistlib.dumps(dict(HostID='USB')))
            self.assertNotEqual(self.run_export(source, output).returncode, 0)
            self.assertFalse(output.exists())

if __name__ == '__main__': unittest.main()
