#!/usr/bin/env python3
"""Offline build from pinned source archives; never installs a system driver.

The FUSE link interface is a .tbd, like an SDK link stub. A separately installed
macFUSE runtime is required to execute ntfs-3g. Health and image tools are static.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import hashlib, os, platform, shutil, subprocess

ROOT = Path(__file__).resolve().parent.parent
BUILD = Path(os.environ.get("MACNTFS_ENGINE_BUILD", ROOT / "build/engine")).resolve()
SOURCE = ROOT / "Vendor/source/ntfs-3g_ntfsprogs-2026.9.28.tgz"
LIBRARY = ROOT / "Vendor/source/macfuse-library-7a6cdd2.tar.gz"
assert hashlib.sha256(SOURCE.read_bytes()).hexdigest() == "350d9415c59f7c3fa74e23985ad2d56423c6a168337368f672e2e362d8f295c8"
assert hashlib.sha256(LIBRARY.read_bytes()).hexdigest() == "3d6c946d3775a7915f2c974b75612dc509e9f094864b9c1d729afd85c73936c8"
BUILD.mkdir(parents=True, exist_ok=True)
subprocess.run(["tar", "-xzf", str(LIBRARY), "-C", str(BUILD)], check=True)
HEADERS = BUILD / "library-7a6cdd2b6e11071a706f4295aa931c65223ba953/include"
SDK = BUILD / "fuse-sdk"
SDK.mkdir(exist_ok=True)
symbols = "fuse_version fuse_mount fuse_unmount fuse_new fuse_destroy fuse_loop fuse_get_context fuse_get_session fuse_set_signal_handlers fuse_opt_add_arg fuse_opt_free_args".split()
(SDK / "libfuse.tbd").write_text("--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-macos, x86_64-macos ]\ninstall-name: '/usr/local/lib/libfuse.2.dylib'\ncurrent-version: 2.9.9\ncompatibility-version: 2.0.0\nexports:\n  - targets: [ arm64-macos, x86_64-macos ]\n    symbols: [ " + ", ".join("_" + s for s in symbols) + " ]\n...\n")
OUT = ROOT / "Resources/Engine"
OUT.mkdir(parents=True, exist_ok=True)
tools = {"ntfs-3g": "src/ntfs-3g", "macntfs-health": "macntfs-health",
         "mkntfs": "ntfsprogs/mkntfs", "ntfscp": "ntfsprogs/ntfscp", "ntfscat": "ntfsprogs/ntfscat", "fixture-dirty": "fixture-dirty"}
def build_arch(arch):
    directory = BUILD / arch
    directory.mkdir(exist_ok=True)
    # Restore the pinned input even on incremental builds. Apply exactly once.
    subprocess.run(["tar", "-xzf", str(SOURCE), "-C", str(directory)], check=True)
    src = directory / "ntfs-3g-2026.9.28"
    subprocess.run(["/usr/bin/patch", "-f", "-F", "0", "-p1", "-i",
                    str(ROOT / "Engine/ntfs-3g-macos.patch")], cwd=src, check=True)
    shutil.copyfile(ROOT / "Engine/device_fd.h", src / "include/ntfs-3g/macntfs_device_fd.h")
    env = dict(os.environ, CC="clang", CFLAGS=f"-O2 -arch {arch} -mmacosx-version-min=13.0",
               LDFLAGS=f"-arch {arch} -mmacosx-version-min=13.0", PKG_CONFIG="/usr/bin/true",
               FUSE_MODULE_CFLAGS=f"-I{HEADERS} -D_FILE_OFFSET_BITS=64",
               FUSE_MODULE_LIBS=f"-L{SDK} -lfuse")
    # Both Darwin targets use the same multi-architecture Xcode tools.
    for tool in ("strip", "nm", "objdump", "ranlib", "ar", "dsymutil", "nmedit", "lipo", "otool"):
        env[tool.upper()] = "/usr/bin/" + tool
    # Static libraries do not need libtool's obsolete -single_module dylib probe.
    env["lt_cv_apple_cc_single_mod"] = "no"
    with (directory / "build.log").open("w") as log:
        def run(args):
            subprocess.run(args, cwd=src, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
        # Autoconf must not try to run an arm64 probe on an Intel Mac.
        cross = []
        if arch != platform.machine():
            darwin = "apple-darwin" + platform.release()
            cross = [f"--build={platform.machine()}-{darwin}", f"--host={arch}-{darwin}"]
        run(["./configure", *cross, "--disable-shared", "--enable-static", "--with-fuse=external",
             "--disable-crypto", "--disable-plugins", "--disable-ldconfig", "--without-uuid", "--without-hd",
             "--prefix=/usr/local"])
        # Keep feature probes independent of warning policy. Enforce it on all C targets.
        flags = ["-Wall", "-Werror"]
        cflags = "CFLAGS=" + env["CFLAGS"] + " " + " ".join(flags)
        run(["make", "-j4", "-C", "libntfs-3g", cflags])
        run(["make", "-j4", "-C", "src", "ntfs-3g", cflags])
        run(["make", "-j4", "-C", "ntfsprogs", "mkntfs", "ntfscp", "ntfscat", cflags])
        run(["clang", *flags, "-O2", "-arch", arch, "-mmacosx-version-min=13.0", "-DHAVE_CONFIG_H",
             "-I.", "-Iinclude/ntfs-3g", str(ROOT / "Engine/health.c"),
             "libntfs-3g/.libs/libntfs-3g.a", "-framework", "CoreFoundation", "-o", "macntfs-health"])
        run(["clang", *flags, "-O2", "-arch", arch, "-mmacosx-version-min=13.0", "-DHAVE_CONFIG_H",
             "-I.", "-Iinclude/ntfs-3g", str(ROOT / "Engine/fixture.c"),
             "libntfs-3g/.libs/libntfs-3g.a", "-framework", "CoreFoundation", "-o", "fixture-dirty"])
    print(f"Built {arch}", flush=True)

print("macOS: Linux FITRIM/BLKDISCARD and libhd geometry are unavailable.", flush=True)
architectures = ["arm64", "x86_64"]
with ThreadPoolExecutor(max_workers=2) as pool:
    list(pool.map(build_arch, architectures))
for name, relative in tools.items():
    binary = OUT / name if name in ["ntfs-3g", "macntfs-health"] else BUILD / name
    subprocess.run(["lipo", "-create", *[str(BUILD / arch / "ntfs-3g-2026.9.28" / relative) for arch in architectures], "-output", str(binary)], check=True)
    signing = ["codesign", "--force", "--sign", "-", "--options", "runtime"]
    if name == "ntfs-3g": signing += ["--entitlements", str(ROOT / "Resources/Engine.entitlements")]
    subprocess.run(signing + [str(binary)], check=True)
print(OUT)
