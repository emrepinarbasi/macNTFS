#!/usr/bin/env python3
"""Access-mode and busy-unmount barriers, without a device or administrator."""
from pathlib import Path
import importlib.util, os, tempfile, unittest
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location('engine_session', Path(__file__).with_name('user-engine-session.py'))
engine = importlib.util.module_from_spec(spec); spec.loader.exec_module(engine)

class SessionBarriers(unittest.TestCase):
    def testReadOnlyFallbackBlocksAllWriteOperations(self):
        with tempfile.TemporaryDirectory() as directory:
            calls = []
            def state(point):
                calls.append(point)
                if len(calls) >= 3: return {'mountPoint': '/private/tmp', 'fileSystem': 'apfs'}
                return {'mountPoint': str(point), 'fileSystem': 'macfuse', 'readOnly': True}
            p = Mock(); p.ENGINE = '/unused/engine'; p.mounted.side_effect = state
            p.run.return_value.returncode = 0
            process = Mock(); process.poll.return_value = 0; process.returncode = 0
            with patch.object(engine.os, 'open', return_value=99) as opened, \
                 patch.object(engine.os, 'close'), \
                 patch.object(engine.subprocess, 'Popen', return_value=process):
                with self.assertRaisesRegex(RuntimeError, 'access mode differs'):
                    with engine.session(p, '/dev/not-opened', Path(directory), os.getuid(), os.getgid(), False, 'rw', Mock()):
                        self.fail('Read-only fallback must never reach write operations')
                self.assertEqual(opened.call_args.args[1] & os.O_ACCMODE, os.O_RDWR)
                process.terminate.assert_not_called()

    def testBusyUnmountRequiresRetainingClaimAndEngine(self):
        with tempfile.TemporaryDirectory() as directory:
            points = []
            def state(point):
                points.append(point)
                return {'mountPoint': str(point), 'fileSystem': 'macfuse', 'readOnly': False, 'source': '/dev/disk99s1'}
            p = Mock(); p.ENGINE = '/unused/engine'; p.mounted.side_effect = state
            p.plist.side_effect = lambda _: {'MountPoint': str(points[-1]), 'BusProtocol': 'Disk Image', 'WritableVolume': True}
            p.run.return_value.returncode = 1
            process = Mock(); process.poll.return_value = None
            try:
                with patch.object(engine.os, 'open', return_value=99), \
                     patch.object(engine.os, 'close'), \
                     patch.object(engine.subprocess, 'Popen', return_value=process):
                    with self.assertRaises(engine.UnsafeCleanup):
                        with engine.session(p, '/dev/not-opened', Path(directory), os.getuid(), os.getgid(), False, 'rw', Mock()):
                            pass
                    process.terminate.assert_not_called()
                    self.assertTrue(points[0].is_dir())
            finally:
                if points: points[0].rmdir()  # It was always an ordinary empty scratch directory.

if __name__ == '__main__': unittest.main(verbosity=2)
