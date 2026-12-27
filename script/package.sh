#!/bin/bash
# With no arguments this builds an ad-hoc local artifact. The distribution
# path requires an explicit identity and a notarytool profile in Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mode="${1:---local}"
opts=(CODE_SIGN_STYLE=Manual)
case "$mode" in
    --local) opts+=(CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO) ;;
    --release)
        : "${PANEO_DEVELOPER_ID:?Developer ID Application identity required}"
        : "${PANEO_NOTARY_PROFILE:?Keychain profile required}"
        : "${PANEO_SPARKLE_KEY:?Sparkle public key required}"
        : "${PANEO_FEED_URL:?HTTPS appcast URL required}"
        [[ "$PANEO_DEVELOPER_ID" == "Developer ID Application:"* && "$PANEO_FEED_URL" == https://* ]] || exit 64
        opts+=("CODE_SIGN_IDENTITY=$PANEO_DEVELOPER_ID" ENABLE_HARDENED_RUNTIME=YES "OTHER_CODE_SIGN_FLAGS=--timestamp")
        ;;
    *) echo "Use --local or --release" >&2; exit 64 ;;
esac
xcodebuild -project Paneo.xcodeproj -scheme Paneo -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath .build/DerivedData 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO "${opts[@]}" build
app=dist/Paneo.app
mkdir -p dist
stage="$(mktemp -d "$PWD/.build/package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto .build/DerivedData/Build/Products/Release/Paneo.app "$stage/Paneo.app"
helper="$stage/Paneo.app/Contents/XPCServices/PaneoScene.xpc/Contents/MacOS/PaneoScene"
for executable in "$stage/Paneo.app/Contents/MacOS/Paneo" "$helper"; do
    architectures="$(lipo -archs "$executable")"
    [[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]] || exit 65
done
codesign --verify --strict "$helper"
[[ -s "$stage/Paneo.app/Contents/Resources/Scenes/Examples/Orbits/scene.js" ]] || exit 65
if [[ "$mode" == --release ]]; then
    plist="$stage/Paneo.app/Contents/Info.plist"
    plutil -insert SUFeedURL -string "$PANEO_FEED_URL" "$plist"
    plutil -insert SUPublicEDKey -string "$PANEO_SPARKLE_KEY" "$plist"
    codesign --force --options runtime --timestamp --sign "$PANEO_DEVELOPER_ID" "$stage/Paneo.app"
    ditto -c -k --keepParent "$stage/Paneo.app" "$stage/notary.zip"
    xcrun notarytool submit "$stage/notary.zip" --keychain-profile "$PANEO_NOTARY_PROFILE" --wait
    xcrun stapler staple "$stage/Paneo.app"
    xcrun stapler validate "$stage/Paneo.app"
    spctl -a -vv "$stage/Paneo.app"
    rm "$stage/notary.zip"
fi
codesign --verify --deep --strict --verbose=2 "$stage/Paneo.app"
ln -s /Applications "$stage/Applications"
cp LICENSE "$stage/LICENSE.txt"
hdiutil create -quiet -ov -fs HFS+ -volname Paneo -srcfolder "$stage" -format UDZO dist/Paneo.dmg
if [[ "$mode" == --release ]]; then
    codesign --timestamp --sign "$PANEO_DEVELOPER_ID" dist/Paneo.dmg
    xcrun notarytool submit dist/Paneo.dmg --keychain-profile "$PANEO_NOTARY_PROFILE" --wait
    xcrun stapler staple dist/Paneo.dmg
    xcrun stapler validate dist/Paneo.dmg
    generate_appcast dist
fi
hdiutil verify dist/Paneo.dmg
if [[ -e "$app" ]]; then mv "$app" "$stage/old.app"; fi
mv "$stage/Paneo.app" "$app"
shasum -a 256 dist/Paneo.dmg > dist/SHA256SUMS
