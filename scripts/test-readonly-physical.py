#!/usr/bin/env python3
"""Failure barriers only; no administrative or physical-device actions."""
from pathlib import Path
import hashlib, importlib.util, io, json, tempfile, unittest
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location('readonly', Path(__file__).with_name('readonly-physical-test.py'))
probe = importlib.util.module_from_spec(spec); spec.loader.exec_module(probe)

class ReadOnlyBarriers(unittest.TestCase):
    def testUnprivilegedInvocationDoesNotInspectOrOpenDevice(self):
        with patch.object(probe.sys, 'argv', ['readonly-physical-test.py']), \
             patch.object(probe.os, 'geteuid', return_value=501), \
             patch.object(probe.p, 'preflight') as preflight, \
             patch.object(probe.os, 'open') as device_open:
            with self.assertRaisesRegex(RuntimeError, 'own Terminal'):
                probe.main()
            preflight.assert_not_called(); device_open.assert_not_called()

    def testDeniedExclusiveClaimPreventsAnyDeviceOpen(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'work/physical-2026-11-24').mkdir(parents=True)
            # The claim subprocess is mocked. Don't depend on a historical workstation or its signed tools.
            fake = root / 'work/physical-2026-11-24/hold-disk-claim'
            fake.write_bytes(b'claim fixture, never executed')
            digest = hashlib.sha256(fake.read_bytes()).hexdigest()
            claim = Mock(); claim.stdout = io.BytesIO(b'DENIED\n'); claim.stdin = io.BytesIO()
            with patch.object(probe.sys, 'argv', ['readonly-physical-test.py']), \
                 patch.dict(probe.os.environ, {'SUDO_UID': '501'}), \
                 patch.object(probe.os, 'geteuid', return_value=0), \
                 patch.object(probe.p, 'ROOT', root), \
                 patch.object(probe, 'CLAIM', fake), \
                 patch.object(probe, 'CLAIM_HASH', digest), \
                 patch.object(probe.pwd, 'getpwuid', return_value=Mock(pw_gid=20)), \
                 patch.object(probe.p, 'preflight', return_value={'DeviceIdentifier': 'disk6s1'}), \
                 patch.object(probe.subprocess, 'Popen', return_value=claim) as launch, \
                 patch.object(probe.select, 'select', return_value=([claim.stdout], [], [])), \
                 patch.object(probe.os, 'open') as device_open, \
                 patch.object(probe.p, 'health') as health:
                with self.assertRaisesRegex(RuntimeError, 'claim was not acquired'):
                    probe.main()
                device_open.assert_not_called(); health.assert_not_called()
                self.assertEqual(launch.call_count, 1)  # Only the claim holder; never the engine.
                result = json.loads(next(root.rglob('result.json')).read_text())
                self.assertFalse(result['writeTestsStarted']); self.assertFalse(result['passed'])
                self.assertTrue(claim.stdin.closed)

if __name__ == '__main__': unittest.main(verbosity=2)
