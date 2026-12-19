#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${MACNTFS_BUILD_DIR:-$PROJECT_DIR/build}"
python3 "$PROJECT_DIR/scripts/sync-engine-source.py"
xcodebuild -project "$PROJECT_DIR/MacNTFS.xcodeproj" -scheme MacNTFS \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$BUILD_DIR" ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
APP_PATH="$BUILD_DIR/Build/Products/Release/MacNTFS.app"
SIGN_IDENTITY="${MACNTFS_SIGN_IDENTITY:--}"
SIGN_TIME=(--timestamp=none)
if [ "$SIGN_IDENTITY" != "-" ]; then SIGN_TIME=(--timestamp); fi
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "${SIGN_TIME[@]}" \
  --identifier org.macntfs.engine --entitlements "$PROJECT_DIR/Resources/Engine.entitlements" \
  "$APP_PATH/Contents/Resources/Engine/ntfs-3g"
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "${SIGN_TIME[@]}" \
  --identifier org.macntfs.health "$APP_PATH/Contents/Resources/Engine/macntfs-health"
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "${SIGN_TIME[@]}" \
  --identifier org.macntfs.MountHelper "$APP_PATH/Contents/Library/HelperTools/org.macntfs.MountHelper"
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "${SIGN_TIME[@]}" \
  --identifier org.macntfs.MacNTFS "$APP_PATH"
/usr/bin/lipo "$APP_PATH/Contents/MacOS/MacNTFS" -verify_arch arm64
/usr/bin/lipo "$APP_PATH/Contents/MacOS/MacNTFS" -verify_arch x86_64
for COMPONENT in "$APP_PATH/Contents/Library/HelperTools/org.macntfs.MountHelper" \
  "$APP_PATH/Contents/Resources/Engine/ntfs-3g" "$APP_PATH/Contents/Resources/Engine/macntfs-health"; do
  /usr/bin/lipo "$COMPONENT" -verify_arch arm64
  /usr/bin/lipo "$COMPONENT" -verify_arch x86_64
done
/usr/bin/codesign --verify --deep --strict "$APP_PATH"
printf '\nUniversal development app: %s\n' "$APP_PATH"
