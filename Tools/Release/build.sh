#!/bin/bash -e
# Builds LinearMouse Glide for Apple silicon and Intel Macs, signs it and
# packs it into a disk image:
#
#   Tools/Release/build.sh 1.2.3    -> build/release/LinearMouse-Glide-1.2.3.dmg
#
# GLIDE_SIGNING_IDENTITY is the SHA-1 of the signing certificate, and
# GLIDE_SIGNING_KEYCHAIN the keychain that holds it; import-certificate.sh
# prints both. Without them the app is signed ad hoc, and macOS then asks for
# the Accessibility permission again after every update.

VERSION=$1
if [[ ! $VERSION =~ ^([0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?|sha-[0-9a-f]+)$ ]]; then
    echo "usage: Tools/Release/build.sh <version, such as 1.2.3 or 1.2.3-beta.1>" >&2
    exit 2
fi

cd "$(dirname "$0")/../.."
OUT=build/release
STAGE=$OUT/stage
APP="$STAGE/LinearMouse Glide.app"
DMG=$OUT/LinearMouse-Glide-$VERSION.dmg
IDENTITY=${GLIDE_SIGNING_IDENTITY:--}

rm -rf "$OUT"
mkdir -p "$STAGE"

# The production bundle identifier and icon, without leaving Release.xcconfig
# behind for Debug builds.
rm -f Release.xcconfig
trap 'rm -f Release.xcconfig' EXIT
Scripts/configure-release > /dev/null

echo "Building $VERSION..."
xcodebuild -project LinearMouse.xcodeproj -scheme LinearMouse -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath build/ReleaseDerivedData \
    ONLY_ACTIVE_ARCH=NO CURRENT_PROJECT_VERSION="$VERSION" \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
    build > "$OUT/build.log" 2>&1 || {
    grep -E "error:" "$OUT/build.log" | sort -u | head -20
    tail -20 "$OUT/build.log"
    exit 1
}
ditto build/ReleaseDerivedData/Build/Products/Release/LinearMouse.app "$APP"

echo "Signing..."
# The hardened runtime only loads frameworks from the same Apple team, and a
# certificate that isn't from Apple has no team, so Sparkle needs an exception.
ENTITLEMENTS=$OUT/release.entitlements
cp LinearMouse/LinearMouse.entitlements "$ENTITLEMENTS"
/usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$ENTITLEMENTS"

sign() {
    codesign --force --sign "$IDENTITY" ${GLIDE_SIGNING_KEYCHAIN:+--keychain "$GLIDE_SIGNING_KEYCHAIN"} \
        --options runtime --timestamp=none "$@"
}
# From the inside out: a signature covers the code nested in it.
SPARKLE=$APP/Contents/Frameworks/Sparkle.framework
sign --preserve-metadata=entitlements "$SPARKLE"/Versions/B/XPCServices/*.xpc
sign "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict "$APP"

echo "Packing..."
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -format UDZO -srcfolder "$STAGE" -volname "LinearMouse Glide" "$DMG"
echo "$DMG"
