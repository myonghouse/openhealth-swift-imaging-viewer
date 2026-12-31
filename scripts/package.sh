#!/bin/bash
set -euo pipefail
SIGN_ID="${SIGN_ID:-}"
cd "$(dirname "$0")/.."
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/OpenHealth Imaging.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/AppIcon.iconset"
cp -R "imaging/public/atlas" "$app/Contents/Resources/"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$app/Contents/"
swift scripts/icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
for arch in arm64 x86_64; do
    swift build -j 2 --arch "$arch" -c release --product ImagingViewer
    bin=$(swift build --arch "$arch" -c release --show-bin-path)
    cp "$bin/ImagingViewer" "$stage/$arch"
done
exe="$app/Contents/MacOS/ImagingViewer"
xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$exe"
for arch in arm64 x86_64; do xcrun lipo "$exe" -verify_arch "$arch"; done
if [[ -n "$SIGN_ID" ]]; then
    codesign --force --options runtime --sign "$SIGN_ID" --timestamp "$app"
else
    codesign --force --sign - --timestamp=none "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/OpenHealth-Imaging.zip"
mv -f "$stage/OpenHealth-Imaging.zip" dist/
echo "Packaged dist/OpenHealth-Imaging.zip"
