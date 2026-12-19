#!/bin/bash
# Run on a fresh ad-hoc development app only, before Developer ID export.
# Preserve the binary UUID and keep the dSYM outside the distributed bundle.
set -euo pipefail
app="$1"
cd "$app"
codesign -dv . 2>&1 | grep -F 'Signature=adhoc' >/dev/null
for file in Contents/Library/HelperTools/org.macntfs.MountHelper Contents/MacOS/MacNTFS; do
    uuid="$(dwarfdump --uuid "$file")"
    /usr/bin/strip -S "$file"
    test "$uuid" = "$(dwarfdump --uuid "$file")"
    if LC_ALL=C /usr/bin/grep -aqE '/Users/[^/]+/(Documents|Library|Desktop)/|/Volumes/[^/]+/.+/Sources/' "$file"; then
        echo 'Unexpected local build path.' >&2
        exit 1
    fi
done
codesign --force --sign - --options runtime --timestamp=none --identifier org.macntfs.MountHelper Contents/Library/HelperTools/org.macntfs.MountHelper
codesign --force --sign - --options runtime --timestamp=none --identifier org.macntfs.MacNTFS .
codesign --verify --deep --strict --all-architectures .
