#!/usr/bin/env python3
"""One selected physical volume; O_RDONLY only. Never transitions to writing."""
from pathlib import Path
import datetime, fcntl, hashlib, importlib.util, json, os, pwd, select
import subprocess, sys, tempfile, time

spec = importlib.util.spec_from_file_location('physical', Path(__file__).with_name('physical-test.py'))
p = importlib.util.module_from_spec(spec); spec.loader.exec_module(p)
CLAIM = p.ROOT / 'work/physical-2026-11-24/hold-disk-claim'
CLAIM_HASH = '0275248bdbb1167afa0d76a168c37e10b99db2753789267ce33a0efb9334e359'

def main():
    if sys.argv[1:]: raise RuntimeError('This diagnostic accepts no device or write options.')
    if os.geteuid() != 0 or os.environ.get('SUDO_UID') != '501':
        raise RuntimeError('Run the read-only .command in your own Terminal as desktop user 501.')
    target = p.preflight()
    if hashlib.sha256(CLAIM.read_bytes()).hexdigest() != CLAIM_HASH:
        raise RuntimeError('Disk claim tool changed.')
    uid = 501; gid = pwd.getpwuid(uid).pw_gid; device = target['DeviceIdentifier']
    log = p.ROOT / 'work/physical-2026-11-24' / ('readonly-fd-' + datetime.datetime.now().strftime('%Y%m%d-%H%M%S'))
    log.mkdir(mode=0o755)
    lock = open(p.ROOT / 'work/physical-2026-11-24/manual-test.lock', 'a')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    report = {'targetUUID': p.TARGET_UUID, 'device': device, 'writeTestsStarted': False,
              'passed': False, 'inheritedAccess': 'O_RDONLY', 'engineUID': uid}
    claim = engine = None; descriptor = None; point = None
    try:
        with (log / 'claim.stderr').open('wb') as err:
            claim = subprocess.Popen([str(CLAIM), device, p.TARGET_UUID], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=err)
        if not select.select([claim.stdout], [], [], 15)[0] or claim.stdout.readline() != b'READY\n':
            raise RuntimeError('Exclusive Disk Arbitration claim was not acquired.')
        report['diskClaimed'] = True
        if p.identify()['DeviceIdentifier'] != device: raise RuntimeError('Device identity changed.')
        serial = p.boot_identity(device)
        if serial != 'e705fd5611fd5602': raise RuntimeError('Selected NTFS boot serial differs.')
        report['ntfsSerial'] = serial
        p.health(device, log, 'health-before')
        descriptor = os.open('/dev/' + device, os.O_RDONLY | os.O_CLOEXEC)
        point = Path(tempfile.mkdtemp(prefix='MacNTFS-Physical-RO-', dir='/private/tmp'))
        os.chown(point, uid, gid)
        if point.stat().st_uid != uid: raise RuntimeError('Mount directory ownership differs.')
        options = 'ro,no_detach,backend=fskit,local,norecover,nosuid,nodev,default_permissions,uid=501,gid=%d,umask=077' % gid
        with (log / 'engine.stdout').open('wb') as out, (log / 'engine.stderr').open('wb') as err:
            engine = subprocess.Popen([str(p.ENGINE), '/dev/' + device, str(point), '-o', options],
                stdin=subprocess.DEVNULL, stdout=out, stderr=err, pass_fds=(descriptor,),
                user=uid, group=gid, extra_groups=[],
                env={'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'LANG': 'en_US.UTF-8',
                     'HOME': pwd.getpwuid(uid).pw_dir, 'MACNTFS_DEVICE_FD': str(descriptor)})
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            if claim.poll() is not None: raise RuntimeError('Exclusive claim holder exited.')
            current = p.mounted(point)
            if current['mountPoint'] == str(point):
                if current['fileSystem'] != 'macfuse' or current['readOnly'] is not True:
                    raise RuntimeError('Mount driver or read-only state differs.')
                # FSKit creates a synthetic disk image; preserve both identities in the report.
                source = p.plist(['/usr/sbin/diskutil', 'info', '-plist', current['source']])
                if source.get('BusProtocol') != 'Disk Image' or source.get('WritableVolume') is not False or source.get('MountPoint') != str(point):
                    raise RuntimeError('FSKit synthetic mount metadata differs.')
                physical = p.plist(['/usr/sbin/diskutil', 'info', '-plist', device])
                if physical.get('MountPoint') or physical.get('VolumeUUID') != p.TARGET_UUID or p.boot_identity(device) != serial:
                    raise RuntimeError('Underlying disk identity or mount state changed.')
                report['mount'] = current
                report['syntheticSource'] = source['DeviceIdentifier']
                # Read the root only; do not save names or touch individual files.
                check = subprocess.run(['/usr/bin/python3', '-c',
                    'import os,sys; print(len(os.listdir(sys.argv[1])))', str(point)],
                    user=uid, group=gid, extra_groups=[], capture_output=True, timeout=20)
                if check.returncode: raise RuntimeError('User-level read-only enumeration failed.')
                report['rootEntryCount'] = int(check.stdout)
                break
            if engine.poll() is not None: raise RuntimeError('Engine exited before actual mount; see engine.stderr.')
            time.sleep(.2)
        else: raise RuntimeError('No actual read-only mount was verified. No write test will run.')
        if p.run(['/sbin/umount', point]).returncode:
            raise RuntimeError('Normal unmount failed. Do not disconnect the disk.')
        engine.wait(timeout=10)
        if engine.returncode != 0: raise RuntimeError('Engine exited with an error after unmount.')
        os.close(descriptor); descriptor = None
        p.health(device, log, 'health-after')
        report['passed'] = True
        print('PASS: read-only mount, user-level enumeration, normal unmount and clean health.', flush=True)
    except BaseException as error:
        report['error'] = str(error)
        raise
    finally:
        # Keep the claim until the engine stops. Never terminate a mounted engine.
        safe_release = True
        if point is not None:
            if p.mounted(point)['mountPoint'] == str(point):
                if p.run(['/sbin/umount', point]).returncode:
                    safe_release = False
                    report['cleanupError'] = 'Normal unmount failed. Leave the drive connected.'
            if safe_release and engine is not None and engine.poll() is None:
                engine.terminate()
                try: engine.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    report['cleanupPendingPID'] = engine.pid; safe_release = False
            if safe_release: point.rmdir()
        if descriptor is not None: os.close(descriptor)
        if claim is not None and safe_release:
            claim.stdin.close()
            try: claim.wait(timeout=5)
            except subprocess.TimeoutExpired: report['claimCleanupPendingPID'] = claim.pid
            claim.stdout.close()
        if not safe_release: report['passed'] = False
        (log / 'result.json').write_text(json.dumps(report, indent=2))
        lock.close()
        print('Results:', log, flush=True)
        if not safe_release:
            print('Cleanup incomplete. Leave the drive connected; see result.json.', file=sys.stderr)

if __name__ == '__main__':
    try: main()
    except Exception as error:
        print('STOP:', error, file=sys.stderr); sys.exit(1)
