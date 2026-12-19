#!/bin/bash
# Recompile the actual comparison and conversion functions with alignment checks.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
build="${1:-${MACNTFS_ENGINE_BUILD:-$root/build/engine}}"
for arch in arm64 x86_64; do
    src="$build/$arch/ntfs-3g-2026.9.28"
    clang -arch "$arch" -mmacosx-version-min=13.0 -O2 -Wall -Werror \
        -fsanitize=alignment -fno-sanitize-recover=alignment -DHAVE_CONFIG_H \
        -I"$src" -I"$src/include/ntfs-3g" "$root/Engine/test_packed_names.c" \
        "$src/libntfs-3g/collate.c" "$src/libntfs-3g/unistr.c" \
        "$src/libntfs-3g/.libs/libntfs-3g.a" -framework CoreFoundation \
        -o "$build/$arch/test-packed-names"
done
"$build/$(uname -m)/test-packed-names"
