#!/usr/bin/env python3
"""Regression checks for mount failure cleanup. Never opens a physical device."""
from pathlib import Path
import importlib.util
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location('physical', Path(__file__).with_name('physical-test.py'))
physical = importlib.util.module_from_spec(spec)
spec.loader.exec_module(physical)

class CleanupTests(unittest.TestCase):
    def testFailedMountNeverYieldsForFileIO(self):
        with tempfile.TemporaryDirectory() as directory:
            process = Mock(); process.poll.return_value = 1
            info = {'mountPoint': '/Volumes', 'source': '/dev/other'}
            with patch.object(physical, 'identify', return_value={'DeviceIdentifier': 'disk6s1'}), \
                 patch.object(physical, 'boot_identity', return_value='serial'), \
                 patch.object(physical.os, 'mkdir'), patch.object(physical.os, 'rmdir') as remove, \
                 patch.object(physical, 'mounted', return_value=info), \
                 patch.object(physical.subprocess, 'Popen', return_value=process):
                with self.assertRaisesRegex(RuntimeError, 'exited before a real mount'):
                    with physical.session('disk6s1', 'serial', Path(directory), 501, 20, True, 'probe'):
                        self.fail('File I/O must not start')
                remove.assert_called_once()
                process.terminate.assert_not_called()

    def testModalDialogTimeoutPreservesVerificationError(self):
        with tempfile.TemporaryDirectory() as directory:
            process = Mock(); process.poll.return_value = None; process.pid = 124
            process.wait.side_effect = subprocess.TimeoutExpired('engine', 5)
            info = {'mountPoint': '/Volumes', 'source': '/dev/other'}
            with patch.object(physical, 'identify', return_value={'DeviceIdentifier': 'disk6s1'}), \
                 patch.object(physical, 'boot_identity', return_value='serial'), \
                 patch.object(physical.os, 'mkdir'), patch.object(physical.os, 'rmdir') as remove, \
                 patch.object(physical, 'mounted', return_value=info), \
                 patch.object(physical.subprocess, 'Popen', return_value=process), \
                 patch.object(physical.time, 'monotonic', side_effect=[0, 26]):
                with self.assertRaisesRegex(RuntimeError, 'Mount verification timed out'):
                    with physical.session('disk6s1', 'serial', Path(directory), 501, 20, True, 'probe'):
                        self.fail('File I/O must not start')
                process.terminate.assert_called_once()
                remove.assert_not_called()
                self.assertIn('PID=124', (Path(directory) / 'probe-cleanup-pending.txt').read_text())

    def testBusyMountIsNeverTerminatedOrForced(self):
        with tempfile.TemporaryDirectory() as directory:
            process = Mock(); process.poll.return_value = None
            def info(point):
                return {'mountPoint': str(point), 'source': '/dev/disk6s1', 'fileSystem': 'macfuse', 'readOnly': True}
            denied = Mock(returncode=1)
            with patch.object(physical, 'identify', return_value={'DeviceIdentifier': 'disk6s1'}), \
                 patch.object(physical, 'boot_identity', return_value='serial'), \
                 patch.object(physical.os, 'mkdir'), patch.object(physical.os, 'rmdir') as remove, \
                 patch.object(physical, 'mounted', side_effect=info), \
                 patch.object(physical.subprocess, 'Popen', return_value=process), \
                 patch.object(physical, 'run', return_value=denied):
                with self.assertRaisesRegex(RuntimeError, 'Normal unmount failed'):
                    with physical.session('disk6s1', 'serial', Path(directory), 501, 20, True, 'probe'):
                        pass
                process.terminate.assert_not_called()
                remove.assert_not_called()

if __name__ == '__main__':
    unittest.main(verbosity=2)
