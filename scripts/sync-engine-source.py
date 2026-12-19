#!/usr/bin/env python3
"""Accompany each engine binary with complete corresponding source and licenses."""
from pathlib import Path
import shutil

root = Path(__file__).resolve().parent.parent
kit = root / "Resources/Engine/CorrespondingSource"
paths = ["Engine/health.c", "Engine/fixture.c", "Engine/device_fd.h", "Engine/test_device_fd.c",
         "Engine/ntfs-3g-macos.patch", "Engine/test_packed_names.c", "scripts/test-packed-names.sh",
         "Engine/test_create_reparse.c", "scripts/test-create-reparse.sh", "scripts/build-engine.py",
         "Resources/Engine.entitlements", "Vendor/source/ntfs-3g_ntfsprogs-2026.9.28.tgz",
         "Vendor/source/macfuse-library-7a6cdd2.tar.gz", "Vendor/licenses/NTFS-3G-GPL-2.txt",
         "Vendor/licenses/macFUSE-library-LGPL-2.txt"]
for relative in paths:
    target = kit / relative
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(root / relative, target)
(kit / "README.txt").write_text("""Complete corresponding source for NTFS-3G 2026.9.28 and macntfs-health 0.2.0.
To rebuild on macOS with Xcode and Python 3, run python3 scripts/build-engine.py
The original source archive is unchanged. The build applies Engine/ntfs-3g-macos.patch
and installs Engine/device_fd.h in the build tree. The patch includes support for
inherited device descriptors, safe child inode initialization for reparse parents,
byte-aligned UTF-16LE names and foreground operation under MacNTFS supervision.
MACNTFS_DEVICE_FD must match the device identity and requested access mode.
Invalid descriptors fail closed. Linux FITRIM and BLKDISCARD are unavailable.
No system driver is installed. FUSE needs a separately installed macFUSE runtime.
Run these regression tests after building.
    bash scripts/test-create-reparse.sh
    bash scripts/test-packed-names.sh
""")
shutil.copyfile(root / "Vendor/licenses/NTFS-3G-GPL-2.txt", root / "Resources/Engine/COPYING")
(root / "Resources/Engine/NOTICE.txt").write_text("NTFS-3G 2026.9.28 / macntfs-health 0.2.0\nGPL-2.0-or-later. License: COPYING. Full corresponding source and build instructions: CorrespondingSource/.\nUpstream: https://github.com/tuxera/ntfs-3g\nThe separate macFUSE installer and its license are in Resources/Components for noncommercial use. Library header source and LGPL notices are included in CorrespondingSource/Vendor/.\n")
