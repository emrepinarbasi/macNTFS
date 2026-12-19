#!/bin/bash
# Build the real create callback against the matching NTFS-3G static library.
# No FUSE service, filesystem mount or physical device is needed.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
build="${1:-${MACNTFS_ENGINE_BUILD:-$root/build/engine}}"
headers="$build/library-7a6cdd2b6e11071a706f4295aa931c65223ba953/include"
for arch in arm64 x86_64; do
    src="$build/$arch/ntfs-3g-2026.9.28"
    clang -arch "$arch" -mmacosx-version-min=13.0 -O2 -Wall \
        -Werror -ftrivial-auto-var-init=pattern \
        -DHAVE_CONFIG_H -DFUSE_USE_VERSION=26 -D_FILE_OFFSET_BITS=64 \
        -I"$src" -I"$src/src" -I"$src/include/ntfs-3g" -I"$headers" \
        "$root/Engine/test_create_reparse.c" "$src/libntfs-3g/.libs/libntfs-3g.a" \
        -framework CoreFoundation -Wl,-dead_strip -o "$build/$arch/test-create-reparse"
done
"$build/$(uname -m)/test-create-reparse"
