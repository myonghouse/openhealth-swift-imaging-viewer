#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for platform in 'iOS' 'iOS Simulator'; do
  xcodebuild -quiet -project Mobile/OpenHealthMobile.xcodeproj -scheme OpenHealthMobile \
    -configuration Release -destination "generic/platform=$platform" \
    -derivedDataPath .build/mobile -jobs "${JOBS:-3}" CODE_SIGNING_ALLOWED=NO build
done
