#!/usr/bin/env bash
# Builds one app unsigned, to check that it compiles:  ci/build.sh Treasurr|PaulsTV
set -euo pipefail
xcodebuild build -project Treasurr.xcodeproj -scheme "$1" -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build -quiet CODE_SIGNING_ALLOWED=NO
test -f "build/Build/Products/Release-iphoneos/$1.app/PrivacyInfo.xcprivacy"
