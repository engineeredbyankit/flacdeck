#!/bin/sh
# Makes the two files a release needs, in dist/:
#   FlacDeck-<version>.dmg  FlacDeck.app next to an Applications shortcut, so it installs
#                           by dragging one onto the other.
#   appcast.xml             what FlacDeck's update check reads: the version, the DMG's link
#                           on GitHub and the DMG's signature from the update key.
# Both go on the GitHub release with the tag <version>.
#
# From Terminal:  sh tools/make-dmg.sh   (does a Release build first)
# Xcode can also run it after a Release build; then it packs that build.
#
# The update key is in this Mac's Keychain, where Sparkle's generate_keys made it. Without it
# you still get the DMG, just no appcast.xml.
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
REPO=https://github.com/engineeredbyankit/flacdeck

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
APPCAST="$ROOT/dist/appcast.xml"

rm -rf "$STAGE" "$DMG" "$APPCAST"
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

# Sparkle's tools come with the Sparkle package, in DerivedData after a build.
GENERATE_APPCAST=$(find "$ROOT/DerivedData" "$HOME/Library/Developer/Xcode/DerivedData" \
    -path "*/artifacts/sparkle/Sparkle/bin/generate_appcast" -type f 2>/dev/null | head -1)
if [ -z "$GENERATE_APPCAST" ]; then
    echo "No appcast.xml: Sparkle's tools aren't in DerivedData yet (build once in Xcode)."
    exit 0
fi
BIN=$(dirname "$GENERATE_APPCAST")

# generate_keys hands its key to generate_appcast through a file in a private temp folder,
# which goes right after. (generate_keys reads the key it made without a Keychain prompt.)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
if ! "$BIN/generate_keys" -x "$WORK/key"; then
    echo "No appcast.xml: generate_keys couldn't give the update key (see above)."
    exit 0
fi
mkdir "$WORK/release"
cp "$DMG" "$WORK/release/"

echo "Making $APPCAST"
"$BIN/generate_appcast" --ed-key-file "$WORK/key" \
    --download-url-prefix "$REPO/releases/download/$VERSION/" \
    -o "$APPCAST" "$WORK/release"
rm -rf "$WORK"
grep -q "sparkle:edSignature=" "$APPCAST"
cat "$APPCAST"
echo "Done. Make a GitHub release with the tag $VERSION and attach both files."
