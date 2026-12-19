#!/bin/bash
# Stage the unmodified vendor image for a personal, noncommercial build.
# Reads a supplied path or the official release. Does not install or mount anything.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
dest="$root/Resources/Components"
test -s "$dest/macFUSE-License.rtf"
file=macfuse-5.5.0.dmg
tmp="$(mktemp -d "$dest/.vendor.XXXXXXXX")"
trap 'rm -f "$tmp/$file"; rmdir "$tmp"' EXIT
if [[ $# -eq 1 ]]; then
    cp "$1" "$tmp/$file"
elif [[ $# -eq 0 ]]; then
    /usr/bin/curl -q --fail --location --proto '=https' --proto-redir '=https' \
        "https://github.com/macfuse/macfuse/releases/download/macfuse-5.5.0/$file" -o "$tmp/$file"
else
    exit 64
fi
printf '%s  %s\n' '92c21ef2db4199bcf5bddc8e6efb57b23ecb9715f74ab38cba2c77ab226d3830' "$tmp/$file" | /usr/bin/shasum -a 256 -c -
/usr/bin/codesign --verify --strict '-R=anchor apple generic and certificate leaf[subject.OU] = "3T5GSNBU6W" and identifier "macfuse-5"' "$tmp/$file"
if [[ -e "$dest/$file" || -L "$dest/$file" ]]; then
    test ! -L "$dest/$file" && cmp "$dest/$file" "$tmp/$file" || exit 1
else
    mv "$tmp/$file" "$dest/$file"
fi
