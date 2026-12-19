#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${MACNTFS_BUILD_DIR:-$PROJECT_DIR/build}"
APP_PATH="$BUILD_DIR/Build/Products/Release/MacNTFS.app"
PACKAGE_ROOT="$BUILD_DIR/package-root"
test -d "$APP_PATH"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")
mkdir -p "$PACKAGE_ROOT"
/usr/bin/ditto "$APP_PATH" "$PACKAGE_ROOT/MacNTFS.app"
# A root-owned protected application location prevents executable/path replacement races.
# No postinstall script, launchctl bootstrap, driver installer or permission change is run.
/usr/bin/pkgbuild --root "$PACKAGE_ROOT" --identifier org.macntfs.installer \
  --version "$VERSION" --install-location '/Library/Application Support/MacNTFS' \
  --ownership recommended "$BUILD_DIR/MacNTFS-$VERSION-development.pkg"
printf '\nPackage: %s\n' "$BUILD_DIR/MacNTFS-$VERSION-development.pkg"
