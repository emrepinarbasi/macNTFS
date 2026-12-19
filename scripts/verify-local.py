#!/usr/bin/env python3
"""Certificate-free development checks. No install, mount or physical disk test."""
from pathlib import Path
import datetime, json, os, subprocess, sys, uuid

PROJECT = Path(__file__).resolve().parent.parent

def main():
    if os.geteuid() == 0:
        raise RuntimeError('Run as your normal desktop user, without sudo.')
    build = Path(os.environ.get('MACNTFS_BUILD_DIR', PROJECT / 'build')).resolve()
    scratch = Path(os.environ.get('MACNTFS_SWIFT_BUILD', build / 'swift')).resolve()
    logs = build / 'verification' / (datetime.datetime.now().strftime('%Y%m%d-%H%M%S') + '-' + uuid.uuid4().hex[:6])
    logs.mkdir(parents=True)
    env = dict(os.environ, MACNTFS_BUILD_DIR=str(build), MACNTFS_SIGN_IDENTITY='-')
    report = {'schemaVersion': 1, 'passed': False, 'physicalTestsRun': False,
              'installationPerformed': False, 'developerIDRequired': False, 'steps': []}
    def run(name, args):
        print(name, flush=True)
        with (logs / (name + '.log')).open('wb') as output:
            result = subprocess.run(list(map(str, args)), cwd=PROJECT, env=env,
                                    stdout=output, stderr=subprocess.STDOUT)
        report['steps'].append({'name': name, 'exitCode': result.returncode})
        if result.returncode: raise RuntimeError(name + ' failed; see ' + str(logs))
    try:
        run('unit-and-xpc-tests', ['swift', 'test', '--package-path', PROJECT, '--scratch-path', scratch])
        run('universal-build', ['bash', PROJECT / 'scripts/build-app.sh'])
        app = build / 'Build/Products/Release/MacNTFS.app'
        run('signature', ['/usr/bin/codesign', '--verify', '--deep', '--strict', app])
        run('diagnostics', [app / 'Contents/MacOS/MacNTFS', '--diagnostics'])
        diagnostics = json.loads((logs / 'diagnostics.log').read_text())
        validation = json.loads((app / 'Contents/Resources/Engine/validation.json').read_text())
        if validation.get('physicalWriteValidated') is not False or diagnostics.get('writeBackendVerified') is not False:
            raise RuntimeError('Expected the unchanged, blocked development validation gate.')
        report['appVersion'] = diagnostics['appVersion']
        report['productionWriteEnabled'] = False
        run('helper-self-check', [app / 'Contents/Library/HelperTools/org.macntfs.MountHelper', '--self-check'])
        report['passed'] = True
    except BaseException as error:
        report['error'] = str(error)
        raise
    finally:
        (logs / 'result.json').write_text(json.dumps(report, indent=2))
        print('Results:', logs, flush=True)

if __name__ == '__main__':
    try: main()
    except Exception as error:
        print('STOP:', error, file=sys.stderr); sys.exit(1)
