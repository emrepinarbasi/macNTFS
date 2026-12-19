#!/bin/bash
# Build an arm64-only application from the same sources as the Universal build.
# Operate only on the derived copy of the engine. Sign the nested code first.
set -euo pipefail
src="$(cd "$(dirname "$0")/.." && pwd)"
out="${MACNTFS_ARM_BUILD:-$src/build/arm64}"
app="$out/Build/Products/Release/MacNTFS.app"
xcodebuild -project "$src/MacNTFS.xcodeproj" -scheme MacNTFS \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$out" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
cd "$app/Contents"
for n in ntfs-3g macntfs-health; do
    f="Resources/Engine/$n"
    if [[ "$(lipo -archs "$f")" != arm64 ]]; then
        lipo -thin arm64 "$f" -output "$f.arm64"
        chmod 0755 "$f.arm64"
        mv -f "$f.arm64" "$f"
    fi
done
sign_component() {
    /usr/bin/codesign --force --sign - --options runtime --timestamp=none "$@"
}
sign_component --identifier org.macntfs.engine --entitlements "$src/Resources/Engine.entitlements" Resources/Engine/ntfs-3g
sign_component --identifier org.macntfs.health Resources/Engine/macntfs-health
sign_component --identifier org.macntfs.MountHelper Library/HelperTools/org.macntfs.MountHelper
sign_component --identifier org.macntfs.MacNTFS "$app"
for bin in MacOS/MacNTFS Library/HelperTools/org.macntfs.MountHelper Resources/Engine/{ntfs-3g,macntfs-health}; do
    [[ "$(lipo -archs "$bin")" == arm64 ]]
    codesign --verify --strict --all-architectures "$bin"
    echo "arm64  $bin"
done
codesign --verify --deep --strict --all-architectures "$app"
