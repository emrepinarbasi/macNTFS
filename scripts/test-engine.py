#!/usr/bin/env python3
"""Real libntfs-3g I/O tests on NEW regular image files; never attaches a disk.
Usage: python3 scripts/test-engine.py /absolute/path/to/engine-build
"""
from pathlib import Path
import hashlib, json, os, shutil, subprocess, sys, tempfile

ROOT = Path(__file__).resolve().parent.parent
BUILD = Path(sys.argv[1]).resolve()
HEALTH = ROOT / "Resources/Engine/macntfs-health"
assert BUILD.is_dir()

def run(name, *args):
    result = subprocess.run([str(BUILD / name), *map(str, args)], capture_output=True, check=True)
    return result.stdout

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def check_health(path, expected):
    before = digest(path)
    result = subprocess.run([str(HEALTH), str(path)], capture_output=True, check=False)
    report = json.loads(result.stdout)
    assert report["health"] == expected, report
    assert report["readOnly"] is True and report["engineVersion"] == "2026.9.28"
    assert result.returncode == (0 if expected == "clean" else 2)
    assert digest(path) == before, "Health inspection modified the image"
    print(f"PASS: {expected} image; read-only inspection leaves SHA-256 unchanged")

with tempfile.TemporaryDirectory(prefix="image-tests-", dir=BUILD) as directory:
    directory = Path(directory)
    clean = directory / "clean.ntfs"
    with clean.open("xb") as stream: stream.truncate(64 * 1024 * 1024)
    run("mkntfs", "-F", "-Q", "-L", "MacNTFS_Test", clean)
    check_health(clean, "clean")
    for name, content in [("hello.txt", b"MacNTFS write engine\n"),
                          ("Turkce-çğıöşü.txt", "Türkçe NTFS dosyası ✓".encode()),
                          ("large.bin", os.urandom(1024 * 1024))]:
        payload = directory / "payload"
        payload.write_bytes(content)
        run("ntfscp", clean, payload, "/" + name)
        actual = run("ntfscat", clean, "/" + name)
        assert hashlib.sha256(actual).digest() == hashlib.sha256(content).digest()
        print(f"PASS: write/read SHA-256 round trip: {name} ({len(content)} bytes)")
    # Exceed a single directory index block. Similar long names force the
    # lookup to compare the suffix while traversing the NTFS index.
    indexed = {"/" + "ş" + "a" * 144 + f"-{n:02d}.txt": f"row {n}".encode()
               for n in range(32)}
    for path, data in indexed.items():
        payload.write_bytes(data)
        run("ntfscp", clean, payload, path)
    for path, data in reversed(indexed.items()):
        assert run("ntfscat", clean, path) == data, path
    print("PASS: 32 long Unicode names in a multi-block directory index")
    check_health(clean, "clean")
    dirty = directory / "dirty.ntfs"
    shutil.copyfile(clean, dirty)
    run("fixture-dirty", dirty)
    check_health(dirty, "dirty")
    hibernated = directory / "hibernated.ntfs"
    shutil.copyfile(clean, hibernated)
    payload = directory / "hiberfil.sys"
    payload.write_bytes(b"hibr" + bytes(4092))
    run("ntfscp", hibernated, payload, "/hiberfil.sys")
    check_health(hibernated, "hibernated")
    damaged = directory / "not-ntfs.img"
    damaged.write_bytes(bytes(8192))
    check_health(damaged, "unknown")
print("All 9 image checks passed. No device was mounted, formatted, unmounted or ejected.")
