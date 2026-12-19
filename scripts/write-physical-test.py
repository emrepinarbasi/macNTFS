#!/usr/bin/env python3
"""One authorized physical disk; private test files and no repairs or formatting."""
from pathlib import Path
import datetime, fcntl, hashlib, importlib.util, json, os, pwd, select
import subprocess, sys, uuid

def load(name, file):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(file))
    module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
    return module

p = load('physical', 'physical-test.py')
ro = load('readonly', 'readonly-physical-test.py')
engine = load('user_engine', 'user-engine-session.py')

def main():
    if sys.argv[1:]: raise RuntimeError('This test accepts no device or mount options.')
    if os.geteuid() != 0 or os.environ.get('SUDO_UID') != '501':
        raise RuntimeError('Run the supplied .command in your own Terminal as desktop user 501.')
    target = p.preflight()
    if hashlib.sha256(ro.CLAIM.read_bytes()).hexdigest() != ro.CLAIM_HASH:
        raise RuntimeError('Claim holder changed.')
    uid = 501; gid = pwd.getpwuid(uid).pw_gid; device = target['DeviceIdentifier']
    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    log = p.ROOT / 'work/physical-2026-11-24' / ('write-fd-' + stamp)
    log.mkdir(mode=0o755)
    lock = open(p.ROOT / 'work/physical-2026-11-24/manual-test.lock', 'a')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    report = {'targetUUID': p.TARGET_UUID, 'device': device, 'engineUID': uid,
              'writeTestsStarted': False, 'passed': False, 'windowsVerified': False,
              'automaticMountingValidated': False}
    claim = None; keep_claim = False
    try:
        with (log / 'claim.stderr').open('wb') as err:
            claim = subprocess.Popen([str(ro.CLAIM), device, p.TARGET_UUID, '--explicit-release'],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err)
        if not select.select([claim.stdout], [], [], 15)[0] or claim.stdout.readline() != b'READY\n':
            raise RuntimeError('Exclusive Disk Arbitration claim was not acquired; no writing allowed.')
        report['diskClaimed'] = True
        serial = p.boot_identity(device)
        if serial != 'e705fd5611fd5602': raise RuntimeError('NTFS boot serial differs.')
        report['ntfsSerial'] = serial
        def identity():
            if claim.poll() is not None: raise RuntimeError('Exclusive claim holder exited.')
            if p.identify()['DeviceIdentifier'] != device or p.boot_identity(device) != serial:
                raise RuntimeError('Underlying physical disk identity or mount state changed.')
        identity(); p.health(device, log, 'health-before')
        with engine.session(p, '/dev/' + device, log, uid, gid, True, 'readonly-preflight', identity):
            report['readOnlyMountVerified'] = True
        identity(); p.health(device, log, 'health-before-write')
        name = 'MacNTFS-Test-' + stamp + '-' + uuid.uuid4().hex[:8]
        report['testFolder'] = name
        with engine.session(p, '/dev/' + device, log, uid, gid, False, 'readwrite', identity) as point:
            report['writeTestsStarted'] = True
            # Persist progress before any file creation, even if the worker fails.
            (log / 'result.json').write_text(json.dumps(report, indent=2))
            report['io'] = p.user_io(point, name, uid, gid)
            (log / 'manifest.json').write_text(json.dumps(report['io']['files'], ensure_ascii=False, indent=2))
        identity(); p.health(device, log, 'health-after-write')
        with engine.session(p, '/dev/' + device, log, uid, gid, True, 'readonly-verify', identity) as point:
            report['remount'] = p.user_io(point, name, uid, gid, report['io']['files'])
        identity(); p.health(device, log, 'health-after')
        report['passed'] = True
        print('PASS: create/read/Unicode/rename/delete/1 MB SHA-256 and read-only remount verification.', flush=True)
        print('Test folder retained for Windows verification:', name, flush=True)
    except engine.UnsafeCleanup as error:
        keep_claim = True; report['error'] = str(error)
        report['claimRetainedPID'] = claim.pid if claim is not None else None
        print('STOP: cleanup incomplete. Leave drive connected; claim holder retained.', file=sys.stderr)
        raise
    except BaseException as error:
        report['error'] = str(error); raise
    finally:
        if claim is not None:
            if not keep_claim and claim.poll() is None:
                claim.stdin.write(b'RELEASE\n'); claim.stdin.flush()
            claim.stdin.close()
            if not keep_claim:
                try: claim.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    report['passed'] = False; report['claimCleanupPendingPID'] = claim.pid
            claim.stdout.close()
        (log / 'result.json').write_text(json.dumps(report, ensure_ascii=False, indent=2))
        lock.close()
        print('Results:', log, flush=True)

if __name__ == '__main__':
    try: main()
    except Exception as error:
        print('STOP:', error, file=sys.stderr); sys.exit(1)
