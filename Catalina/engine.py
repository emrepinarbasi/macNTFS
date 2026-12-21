"""Create an isolated, Intel-only copy of the original engine build."""
from pathlib import Path
import os, shutil, subprocess as sp, sys
root = Path(__file__).resolve().parents[1]
stage = Path(os.environ["LEGACY_BUILD"]).resolve() / "stage"
assert not stage.exists(), "Use a fresh LEGACY_BUILD directory"
for directory in ["Engine", "Vendor", "scripts"]:
    shutil.copytree(root/directory, stage/directory)
for item in ["Engine.entitlements", "Engine/validation.json","MacNTFS.icns"]:
    target = stage/"Resources"/item
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(root/"Resources"/item, target)
build = stage/"scripts/build-engine.py"
script = build.read_text().replace("=13.0","=10.15").replace('architectures = ["arm64", "x86_64"]','architectures = ["x86_64"]')
assert script.count("=10.15") == 4 and 'architectures = ["x86_64"]' in script
# A system libfuse.la can redirect -lfuse to the host driver. Pass the exact SDK stub.
script = script.replace('-L{SDK} -lfuse','{SDK}/libfuse.tbd').replace('2.9.9','12.9.0').replace('compatibility-version: 2.0.0','compatibility-version: 12.0.0')
assert 'FUSE_MODULE_LIBS=f"{SDK}/libfuse.tbd"' in script
build.write_text(script)
for name in ["test-packed-names.sh","test-create-reparse.sh"]:
    f = stage/"scripts"/name
    f.write_text(f.read_text().replace("in arm64 x86_64", "in x86_64").replace("=13.0","=10.15"))
for f in [build, stage/"scripts/sync-engine-source.py", stage/"scripts/test-engine.py"]:
    sp.run([sys.executable, "-Bu", f, os.environ["MACNTFS_ENGINE_BUILD"]], cwd=stage, check=True)
for name in ["test-packed-names.sh","test-create-reparse.sh"]:
    sp.run(["bash", stage/"scripts"/name],cwd=stage,check=True)
log = (Path(os.environ["MACNTFS_ENGINE_BUILD"])/"x86_64/build.log").read_text()
assert "warning:" not in log and "error:" not in log
