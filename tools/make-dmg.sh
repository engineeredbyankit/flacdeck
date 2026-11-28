#!/bin/sh
# Makes dist/FlacDeck-<version>.dmg: FlacDeck.app next to an Applications shortcut,
# so it installs by dragging one onto the other.
#
# From Terminal:  sh tools/make-dmg.sh   (does a Release build first)
# Xcode can also run it after a Release build; then it packs that build.
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)

if [ -z "${BUILT_PRODUCTS_DIR:-}" ]; then
    xcodebuild -project FlacDeck.xcodeproj -scheme FlacDeck -configuration Release \
        -derivedDataPath DerivedData/FlacDeck build
    APP="$ROOT/DerivedData/FlacDeck/Build/Products/Release/FlacDeck.app"
else
    APP="$BUILT_PRODUCTS_DIR/FlacDeck.app"
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
STAGE="$ROOT/dist/FlacDeck"
DMG="$ROOT/dist/FlacDeck-$VERSION.dmg"

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/FlacDeck.app"
ln -s /Applications "$STAGE/Applications"

echo "Checking the signature"
codesign --verify --deep --strict --verbose=2 "$STAGE/FlacDeck.app"
codesign -dv "$STAGE/FlacDeck.app" 2>&1 | grep -E "^(Identifier|Authority|TeamIdentifier)=" || true

echo "Making $DMG"
hdiutil create -volname "FlacDeck" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
hdiutil verify "$DMG"
rm -rf "$STAGE"
ls -l "$DMG"
echo "Done"
