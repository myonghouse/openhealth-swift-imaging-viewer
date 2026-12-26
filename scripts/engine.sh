#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../imaging"
if [[ "${1:-}" == --apple ]]; then
    export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-3}"
    exec bash scripts/apple.sh
fi
export MACOSX_DEPLOYMENT_TARGET=13.0
dest="$PWD/apple/Artifacts"
mkdir -p "$dest"
stage=$(mktemp -d "$dest/build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
for target in aarch64-apple-darwin x86_64-apple-darwin; do
    cargo build -j 3 --target-dir target --locked --release --lib --target "$target"
done
lipo -create target/{aarch64,x86_64}-apple-darwin/release/libopenhealth_imaging.a -output "$stage/libopenhealth_imaging.a"
xcodebuild -create-xcframework -library "$stage/libopenhealth_imaging.a" -headers "$PWD/apple/include" -output "$stage/COpenHealthImaging.xcframework"
if [[ -d "$dest/COpenHealthImaging.xcframework" ]]; then mv "$dest/COpenHealthImaging.xcframework" "$stage/previous"; fi
mv "$stage/COpenHealthImaging.xcframework" "$dest/"
