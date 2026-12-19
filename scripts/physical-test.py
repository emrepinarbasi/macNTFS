#!/usr/bin/env python3
"""Explicit, one-disk manual validation. No formatting, repair or force operations.

Requires an interactive administrator invocation. Production validation gates
are never edited. A real read-only mount must succeed before any writable mount.
"""
from pathlib import Path
import contextlib, datetime, fcntl, hashlib, json, os, plistlib, pwd, signal
import stat, subprocess, sys, time, uuid

ROOT = Path('/Volumes/1TB/Codex/2026-11-22/m')
TARGET_UUID = 'D99A06B0-A501-444F-9BDD-723BA30992A5'
ENGINE = ROOT / 'outputs/MacNTFS.app/Contents/Resources/Engine/ntfs-3g'
HEALTH = ROOT / 'outputs/MacNTFS.app/Contents/Resources/Engine/macntfs-health'
MOUNT_INFO = ROOT / 'work/physical-2026-11-24/mount-info'
EXPECTED_HASHES = {
    ENGINE: '7fe20b5722698d11c2c2e3c5144038ab794b1b63252568568a802145b627cf5c',
    HEALTH: 'ee45220dcdd55df33bc40549b95672bd3a3e0f61e9f0d814d2c676f461289b7e',
    MOUNT_INFO: '0c38f6bdf1db121d79bd97aa513286b37b4dceff38372e0ec067f0d8e7de213e',
}

def run(args, **kwargs):
    return subprocess.run(list(map(str, args)), capture_output=True, timeout=40, **kwargs)

def plist(args):
    result = run(args, check=True)
    return plistlib.loads(result.stdout)

def identify():
    listing = plist(['/usr/sbin/diskutil', 'list', '-plist'])
    candidates = []
    for whole in listing['AllDisksAndPartitions']:
        for part in whole.get('Partitions', []):
            if part.get('VolumeUUID') == TARGET_UUID:
                info = plist(['/usr/sbin/diskutil', 'info', '-plist', part['DeviceIdentifier']])
                parent = plist(['/usr/sbin/diskutil', 'info', '-plist', info['ParentWholeDisk']])
                if info.get('Internal') is False and parent.get('VirtualOrPhysical') == 'Physical' and parent.get('BusProtocol') == 'USB':
                    candidates.append(info)
    if len(candidates) != 1:
        raise RuntimeError('Test UUID must identify exactly one external physical USB partition.')
    target = candidates[0]
    if target.get('MountPoint'):
        raise RuntimeError('Target is already mounted; no automatic handover is attempted by this test.')
    if not 1_999_000_000_000 < target['TotalSize'] < 2_001_000_000_000:
        raise RuntimeError('Target size differs from the selected 2 TB drive.')
    return target

def preflight():
    target = identify()
    for path, expected in EXPECTED_HASHES.items():
        if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise RuntimeError('Tool changed: ' + str(path))
    loaded = run(['/usr/bin/kmutil', 'showloaded'], check=True).stdout.decode()
    if 'com.paragon-software.filesystems.ntfs ' in loaded:
        raise RuntimeError('Paragon is loaded; stop it safely before continuing.')
    receipt = plistlib.loads(run(['/usr/sbin/pkgutil', '--pkg-info-plist', 'io.macfuse.installer.components.core'], check=True).stdout)
    if receipt.get('pkg-version') != '5.5.0':
        raise RuntimeError('Expected the verified macFUSE 5.5.0 installation.')
    run(['/usr/bin/codesign', '--verify', '--strict', '-R',
         '=anchor apple generic and certificate leaf[subject.OU] = "3T5GSNBU6W"',
         '/usr/local/lib/libfuse.2.dylib'], check=True)
    return target

def boot_identity(device):
    fd = os.open('/dev/r' + device, os.O_RDONLY)
    try:
        block = os.pread(fd, 512, 0)
    finally:
        os.close(fd)
    if len(block) != 512 or block[3:11] != b'NTFS    ' or block[510:512] != b'\x55\xaa':
        raise RuntimeError('NTFS boot sector could not be verified read-only.')
    return block[72:80].hex()

def health(device, folder, label):
    report = run([HEALTH, '/dev/' + device])
    (folder / (label + '.json')).write_bytes(report.stdout)
    (folder / (label + '.stderr')).write_bytes(report.stderr)
    data = json.loads(report.stdout)
    if report.returncode != 0 or data.get('schemaVersion') != 1 or data.get('engineVersion') != '2026.9.28' or data.get('readOnly') is not True or data.get('health') != 'clean' or data.get('errorNumber') != 0:
        raise RuntimeError('Health is not verified clean; no writing is allowed.')

def mounted(point):
    result = run([MOUNT_INFO, point])
    if result.returncode:
        raise RuntimeError('Mount state could not be inspected.')
    return json.loads(result.stdout)

@contextlib.contextmanager
def session(device, serial, folder, uid, gid, read_only, label):
    point = Path('/Volumes') / ('MacNTFS-Test-' + uuid.uuid4().hex[:12])
    os.mkdir(point, 0o755)
    process = None
    try:
        if identify()['DeviceIdentifier'] != device or boot_identity(device) != serial:
            raise RuntimeError('Device identity changed before mount.')
        options = 'no_detach,backend=fskit,local,norecover,nosuid,nodev,allow_other,default_permissions,uid=%d,gid=%d,umask=077' % (uid, gid)
        if read_only:
            options = 'ro,' + options
        with (folder / (label + '.stdout')).open('wb') as out, (folder / (label + '.stderr')).open('wb') as err:
            process = subprocess.Popen([str(ENGINE), '/dev/' + device, str(point), '-o', options],
                                       stdin=subprocess.DEVNULL, stdout=out, stderr=err,
                                       env={'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'LANG': 'en_US.UTF-8'})
            deadline = time.monotonic() + 25
            while time.monotonic() < deadline:
                current = mounted(point)
                if current['mountPoint'] == str(point):
                    if current['source'] != '/dev/' + device or current['readOnly'] != read_only:
                        raise RuntimeError('Actual mount source or access mode differs from requested mode.')
                    if 'macfuse' not in current['fileSystem'].lower() and 'fskit' not in current['fileSystem'].lower():
                        raise RuntimeError('A different filesystem driver mounted the target.')
                    if boot_identity(device) != serial:
                        raise RuntimeError('NTFS serial changed during mount.')
                    (folder / (label + '-mount.json')).write_text(json.dumps(current, indent=2))
                    print('PASS: actual %s mount: %s' % ('read-only' if read_only else 'read/write', current), flush=True)
                    yield point
                    break
                if process.poll() is not None:
                    raise RuntimeError('NTFS engine exited before a real mount was verified. See ' + label + '.stderr')
                time.sleep(.2)
            else:
                raise RuntimeError('Mount verification timed out. No file tests were started.')
    finally:
        primary_error = sys.exc_info()[1]
        engine_stopped = True
        current = mounted(point)
        if current['mountPoint'] == str(point):
            if current['source'] != '/dev/' + device:
                raise RuntimeError('Mount source changed; refusing cleanup of another filesystem.')
            result = run(['/sbin/umount', point])
            if result.returncode:
                raise RuntimeError('Normal unmount failed; engine left running, no force used. Do not disconnect the drive.')
        if process is not None and process.poll() is None:
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                # Only after the mount is confirmed absent: never terminate a mounted filesystem.
                if mounted(point)['mountPoint'] == str(point):
                    raise RuntimeError('Filesystem still mounted; engine left running.')
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    engine_stopped = False
                    message = 'Unmounted engine is waiting for its dialog to close; PID=%d. Cancel the macFUSE dialog. No force used.' % process.pid
                    (folder / (label + '-cleanup-pending.txt')).write_text(message)
                    print(message, file=sys.stderr, flush=True)
                    if primary_error is None:
                        raise RuntimeError(message)
        if engine_stopped:
            os.rmdir(point)

def user_io(point, folder_name, uid, gid, manifest=None):
    # File operations execute as the desktop user, with no administrative privileges.
    code = r'''
import hashlib,json,os,pathlib,sys
point=pathlib.Path(sys.argv[1]); name=sys.argv[2]; root=point/name
if not name.startswith('MacNTFS-Test-') or '/' in name:raise RuntimeError('Invalid test directory')
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
if len(sys.argv)>3:
 expected=json.loads(sys.argv[3]);actual={name:sha(root/name) for name in expected}
 if actual!=expected:raise RuntimeError('Hashes differ after read-only remount')
 print(json.dumps({'verifiedAfterRemount':True,'files':actual}));sys.exit(0)
if os.statvfs(point).f_bavail*os.statvfs(point).f_frsize<16*1024*1024:raise RuntimeError('Insufficient free space')
root.mkdir(mode=0o700,exist_ok=False)
data={'small.txt':b'MacNTFS physical test\n','T\u00fcrk\u00e7e-\u00e7\u011f\u0131\u00f6\u015f\u00fc.txt':'T\u00fcrk\u00e7e NTFS yazma testi \u2713\n'.encode(),'one-megabyte.bin':os.urandom(1024*1024)}
expected={}
for name,content in data.items():
 p=root/name
 with p.open('xb') as f:f.write(content);f.flush();os.fsync(f.fileno())
 reference=hashlib.sha256(content).hexdigest()
 if sha(p)!=reference:raise RuntimeError('Initial SHA-256 mismatch')
 expected[name]=reference
renamed=root/'renamed-small.txt'
if renamed.exists():raise RuntimeError('Rename destination already exists')
(root/'small.txt').rename(renamed);expected['renamed-small.txt']=expected.pop('small.txt')
temp=root/'delete-test.txt'
with temp.open('xb') as f:f.write(b'Only this newly created file is deleted.');f.flush();os.fsync(f.fileno())
temp.unlink()
if temp.exists():raise RuntimeError('Delete verification failed')
print(json.dumps({'created':True,'renamePassed':True,'deletePassed':True,'files':expected},ensure_ascii=False))
'''
    def drop():
        os.setgroups([]); os.setgid(gid); os.setuid(uid)
    args = ['/usr/bin/python3', '-c', code, str(point), folder_name]
    if manifest is not None:
        args.append(json.dumps(manifest))
    if os.geteuid() != 0 and (os.getuid() != uid or os.getgid() != gid):
        raise RuntimeError('File test must run as the selected desktop user.')
    result = subprocess.run(args, capture_output=True, timeout=60, preexec_fn=drop if os.geteuid() == 0 else None)
    if result.returncode:
        raise RuntimeError('User-level file test failed: ' + result.stderr.decode(errors='replace'))
    return json.loads(result.stdout)

def main():
    target = preflight()
    print('Selected target:', target['DeviceIdentifier'], TARGET_UUID, flush=True)
    if sys.argv[1:] == ['--preflight-only']:
        print('Read-only metadata preflight passed. No device was opened for writing.', flush=True)
        return
    raise RuntimeError('Retired root-engine write test. Use readonly-physical-test.py; writing remains disabled.')
    if os.geteuid() != 0:
        raise RuntimeError('Administrator invocation is required; run the supplied .command in your own Terminal.')
    uid = int(os.environ.get('SUDO_UID', '0'))
    if uid != 501:
        raise RuntimeError('Expected the selected desktop user UID 501.')
    gid = pwd.getpwuid(uid).pw_gid
    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    folder = ROOT / 'work/physical-2026-11-24' / ('manual-' + stamp)
    folder.mkdir(mode=0o755)
    summary = {'targetUUID': TARGET_UUID, 'device': target['DeviceIdentifier'], 'writeTestsStarted': False,
               'passed': False, 'windowsVerified': False, 'automaticMountingValidated': False}
    lock = open(ROOT / 'work/physical-2026-11-24/manual-test.lock', 'a')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    device = target['DeviceIdentifier']
    try:
        serial = boot_identity(device)
        summary['ntfsSerial'] = serial
        health(device, folder, 'health-before')
        with session(device, serial, folder, uid, gid, True, 'readonly-preflight'):
            summary['readOnlyMountVerified'] = True
        health(device, folder, 'health-before-write')
        folder_name = 'MacNTFS-Test-' + stamp + '-' + uuid.uuid4().hex[:8]
        summary['testFolder'] = folder_name
        with session(device, serial, folder, uid, gid, False, 'readwrite') as point:
            summary['writeTestsStarted'] = True
            summary['io'] = user_io(point, folder_name, uid, gid)
        with session(device, serial, folder, uid, gid, True, 'readonly-verify') as point:
            summary['remount'] = user_io(point, folder_name, uid, gid, summary['io']['files'])
        health(device, folder, 'health-after')
        summary['passed'] = True
        print('PASS: create/read/rename/delete/Unicode/1 MB SHA-256 and read-only remount checks.', flush=True)
        print('Test folder retained for Windows verification: ' + folder_name, flush=True)
    except Exception as error:
        summary['error'] = str(error)
        raise
    finally:
        (folder / 'result.json').write_text(json.dumps(summary, ensure_ascii=False, indent=2))
        print('Result:', folder / 'result.json', flush=True)

if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print('STOP: ' + str(error), file=sys.stderr, flush=True)
        sys.exit(1)
