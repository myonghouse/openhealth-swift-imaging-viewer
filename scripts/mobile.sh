#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for platform in 'iOS' 'iOS Simulator'; do
  xcodebuild -quiet -project Mobile/OpenHealthMobile.xcodeproj -scheme OpenHealthMobile \
    -configuration Release -destination "generic/platform=$platform" \
    -derivedDataPath .build/mobile -jobs "${JOBS:-3}" CODE_SIGNING_ALLOWED=NO build
  sdk=iphoneos
  if [[ "$platform" == "iOS Simulator" ]]; then sdk=iphonesimulator; fi
  info=".build/mobile/Build/Products/Release-$sdk/OpenHealthMobile.app/Info.plist"
  for key in CFBundleShortVersionString CFBundleVersion; do
    expected=$(plutil -extract "$key" raw Resources/Info.plist)
    actual=$(plutil -extract "$key" raw "$info")
    if [[ "$actual" != "$expected" ]]; then
      echo "$platform $key is $actual, expected $expected" >&2
      exit 1
    fi
  done
done
