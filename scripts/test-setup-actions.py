"""Exercise the app's fixed setup scripts on temporary files only, without admin privileges."""
import os
from pathlib import Path
import re
import shlex
import subprocess
import tempfile
from textwrap import dedent
import sys

def checked(argv, ok=True):
    result = subprocess.run(argv, capture_output=True)
    if (result.returncode == 0) != ok:
        raise RuntimeError(result.stderr.decode() or f"Unexpected exit {result.returncode}")

def run(command, *args, ok=True):
    checked(["/bin/sh", "-c", command, "MacNTFS", *args], ok)

if os.geteuid() < 501:
    sys.exit("Run as a regular macOS user.")
source = (Path(__file__).resolve().parents[1] / "Sources/App/SetupActions.swift").read_text()
with tempfile.TemporaryDirectory(prefix="MacNTFS Setup ' ") as temp:
    directory = Path(temp)
    scripts = re.findall('let script = """(.*?)"""', source, re.S)
    assert len(scripts) == 2
    for i, script in enumerate(scripts):
        checked(["/usr/bin/osacompile", "-o", directory / f"{i}.scpt", "-e", dedent(script)])
    grant, install = map(dedent, re.findall('let command = #"""(.*?)"""#', source, re.S))
    for code in (grant, install):
        checked(["/bin/sh", "-n", "-c", code])
    print("PASS AppleScript compilation and shell syntax")
    user = str(os.geteuid())
    root = directory / "MacNTFS"
    grant = grant.replace("'/Library/Application Support/MacNTFS'", shlex.quote(str(root)))
    grant = grant.replace(" = 0 ||", f" = {user} ||").replace(" = 0:755", f" = {user}:755")
    assert "/Library/" not in grant
    root.mkdir()
    record = root / "DriveApprovals" / f"user-{user}"
    first, second = "0"*64, "a"*64
    run(grant, first, "allow", user)
    assert record.read_text() == first and record.stat().st_mode & 0o777 == 0o644
    run(grant, second, "allow", user)
    run(grant, first, "revoke", user, ok=False)
    run(grant, first, "allow", "0", ok=False)
    run(grant, "x"*64, "allow", user, ok=False)
    assert record.read_text() == second and list(record.parent.iterdir()) == [record]
    run(grant, second, "revoke", user)
    assert not record.exists()
    record.symlink_to(directory / "missing")
    run(grant, second, "allow", user, ok=False)
    record.unlink()
    record.parent.rmdir()
    root.rmdir()
    print("PASS single selection, replacement, stale revocation, invalid UID/key, revocation and symlink refusal")
    if len(sys.argv) == 2:
        # Test a supplied signed Build 10. Substitute ownership and both destinations only.
        app = Path(sys.argv[1]).resolve(strict=True)
        install = install.replace("'/Library/Application Support'", shlex.quote(str(directory)))
        install = install.replace("/Applications/MacNTFS.app", shlex.quote(str(directory / "shortcut")))
        install = install.replace(" = 0 ||", f" = {user} ||").replace('chown -R root:wheel "$app"', ':')
        assert all(fragment not in install for fragment in ["/Library/", "/Applications/", "chown"])
        req = ('anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists '
               'and identifier "org.macntfs.MacNTFS" and certificate leaf[subject.OU] = "8L6466N7PQ"')
        run(install, app, req, "9", ok=False)
        assert not root.exists()
        run(install, app, req, "10")
        assert (directory / "shortcut").is_symlink()
        assert (directory / "shortcut").samefile(root / "MacNTFS.app")
        run(install, app, req, "10", ok=False)
        print("PASS signed bundle staging, wrong build rejected, shortcut and no overwrite")
