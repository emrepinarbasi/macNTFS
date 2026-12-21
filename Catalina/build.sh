#!/bin/bash
# Local Intel build only. No installation, notarization or publication.
set -euo pipefail
cd "$(dirname "$0")"
test "$(uname -m)" = x86_64
export LEGACY_BUILD="$(mktemp -d /private/tmp/macntfs-catalina.XXXXXXXX)"
export MACNTFS_ENGINE_BUILD="$LEGACY_BUILD/engine"
echo "Build directory $LEGACY_BUILD"
file=macfuse-4.10.2.dmg
if [ "$#" -eq 1 ]; then
    cp "$1" "$LEGACY_BUILD/$file"
else
    curl -q --fail --location --proto '=https' --proto-redir '=https' \
        "https://github.com/macfuse/macfuse/releases/download/macfuse-4.10.2/$file" -o "$LEGACY_BUILD/$file"
fi
printf '%s  %s\n' fcca8ec48742288dccdd36db65bb92c4fe4bc23c2c7c5b76aa0ac68e06aebe88 "$LEGACY_BUILD/$file" | /usr/bin/shasum -a 256 -c -
cp macFUSE-License.rtf "$LEGACY_BUILD"
python3 -B prepare.py
python3 -Bu engine.py
clang -Wall -Werror -O2 -arch x86_64 -mmacosx-version-min=10.15 ../Engine/test_device_fd.c -o "$LEGACY_BUILD/test-fd"
"$LEGACY_BUILD/test-fd"
bash compile.sh tests
bash compile.sh helper
bash compile.sh app
python3 -Bu package.py
