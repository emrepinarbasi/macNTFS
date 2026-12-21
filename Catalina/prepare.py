"""Build shared sources without modifying the modern macOS targets."""
import os, shutil, subprocess
from pathlib import Path
here = Path(__file__).resolve().parent
root = here.parent
work = Path(os.environ["LEGACY_BUILD"]).resolve() / "shared"
work.mkdir(exist_ok=True,parents=True)
for section, files in {
    "App": "DiskIdentity DiskMonitor PartitionControl BrandIcon SetupActions",
    "Core": "MediaIdentity MountTable Volume ProcessRunner WritePolicy EngineStatus DriveApproval MacFUSEBackend MacFUSEInstaller",
    "IPC": "MountHelperProtocol"
}.items():
    for name in files.split():
        shutil.copyfile(root / "Sources" / section / (name+".swift"),work / (name+".swift"))
subprocess.run(["patch","-f","-F","0","-p1","-i",here/"legacy.patch"],cwd=work,check=True)
