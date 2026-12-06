#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.0.1}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
STAGING_DIR="$DIST_DIR/dmg-staging"
APP_PATH="$BUILD_DIR/Build/Products/Release/Plumb.app"
DMG_PATH="$DIST_DIR/Plumb-v${VERSION}.dmg"

echo "Building Plumb v${VERSION} (Universal: arm64 + x86_64)..."
xcodebuild \
  -project "$ROOT_DIR/Plumb.xcodeproj" \
  -scheme Plumb \
  -configuration Release \
  -derivedDataPath "$BUILD_DIR" \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  clean build

rm -rf "$STAGING_DIR" "$DMG_PATH"
mkdir -p "$STAGING_DIR"

ditto "$APP_PATH" "$STAGING_DIR/Plumb.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "Creating DMG at $DMG_PATH..."
hdiutil create \
  -volname "Plumb" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

rm -rf "$STAGING_DIR"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "Submitting DMG for notarization with profile '$NOTARY_PROFILE'..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
fi

echo ""
echo "Done! Release artifact:"
echo "  $DMG_PATH"
echo "SHA-256:"
shasum -a 256 "$DMG_PATH"

