#!/usr/bin/env python3
"""FD-based FSKit session shared by the manual harness and image checks."""
from pathlib import Path
import contextlib, json, os, pwd, subprocess, tempfile, time

class UnsafeCleanup(RuntimeError):
    """Keep the Disk Arbitration claim until an operator resolves this mount."""

@contextlib.contextmanager
def session(p, device_path, folder, uid, gid, read_only, label, identity_check):
    point = Path(tempfile.mkdtemp(prefix='MacNTFS-Test-', dir='/private/tmp'))
    process = None; fd = None; safe = False
    try:
        if os.geteuid() == 0: os.chown(point, uid, gid)
        if point.stat().st_uid != uid: raise RuntimeError('Mount directory ownership differs.')
        identity_check()
        fd = os.open(device_path, (os.O_RDONLY if read_only else os.O_RDWR) | os.O_CLOEXEC)
        mode = 'ro,' if read_only else ''
        options = mode + 'no_detach,backend=fskit,local,norecover,nosuid,nodev,default_permissions,uid=%d,gid=%d,umask=077' % (uid, gid)
        credentials = {'user': uid, 'group': gid, 'extra_groups': []} if os.geteuid() == 0 else {}
        if not credentials and (os.getuid() != uid or os.getgid() != gid):
            raise RuntimeError('Engine must run as the selected user.')
        with (folder / (label + '.stdout')).open('wb') as out, (folder / (label + '.stderr')).open('wb') as err:
            process = subprocess.Popen([str(p.ENGINE), str(device_path), str(point), '-o', options],
                stdin=subprocess.DEVNULL, stdout=out, stderr=err, pass_fds=(fd,), **credentials,
                env={'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'LANG': 'en_US.UTF-8',
                     'HOME': pwd.getpwuid(uid).pw_dir, 'MACNTFS_DEVICE_FD': str(fd)})
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            identity_check()
            current = p.mounted(point)
            if current['mountPoint'] == str(point):
                if current['fileSystem'] != 'macfuse' or current['readOnly'] != read_only:
                    raise RuntimeError('Actual filesystem or access mode differs; no file operations allowed.')
                source = p.plist(['/usr/sbin/diskutil', 'info', '-plist', current['source']])
                if source.get('BusProtocol') != 'Disk Image' or source.get('WritableVolume') != (not read_only) or source.get('MountPoint') != str(point):
                    raise RuntimeError('Synthetic FSKit mount metadata differs.')
                (folder / (label + '-mount.json')).write_text(json.dumps(current, indent=2))
                yield point
                break
            if process.poll() is not None: raise RuntimeError('Engine exited before actual mount; see ' + label + '.stderr')
            time.sleep(.2)
        else: raise RuntimeError('Actual mount verification timed out; file operations blocked.')
    finally:
        # Keep the descriptor alive until normal unmount and engine exit.
        try:
            current = p.mounted(point)
            if current['mountPoint'] == str(point):
                if current['fileSystem'] != 'macfuse':
                    raise UnsafeCleanup('Unexpected driver at mount point. Leave drive connected: ' + str(point))
                if p.run(['/sbin/umount', point]).returncode:
                    raise UnsafeCleanup('Normal unmount failed. Leave drive connected: ' + str(point))
                if p.mounted(point)['mountPoint'] == str(point):
                    raise UnsafeCleanup('Mount persists after normal unmount: ' + str(point))
            if process is not None and process.poll() is None:
                try: process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.terminate()  # Mount was verified absent above.
                    try: process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        raise UnsafeCleanup('Unmounted engine did not stop; PID=%d' % process.pid)
            if process is not None and process.returncode != 0:
                # Safe to release, but a nonzero exit must never become success.
                safe = True
                raise RuntimeError('Engine exit status after cleanup: %s' % process.returncode)
            safe = True
        except BaseException as error:
            if not safe and not isinstance(error, UnsafeCleanup):
                raise UnsafeCleanup('Cleanup state is unverified; keep disk claim: ' + str(error)) from error
            raise
        finally:
            if fd is not None: os.close(fd)
            if safe: point.rmdir()
