#!/usr/bin/env bash
# The one place CI's Xcode is named: every macOS job runs this after checkout. A runner without
# that version fails here, by name, instead of building with another one.
set -euo pipefail
VERSION=27.1
DIR="/Applications/Xcode_$VERSION.app/Contents/Developer"
if [[ ! -d "$DIR" ]]; then
  echo "::error::Xcode $VERSION is not on this runner. Installed:" /Applications/Xcode*.app
  exit 1
fi
echo "DEVELOPER_DIR=$DIR" >> "$GITHUB_ENV"
DEVELOPER_DIR="$DIR" xcodebuild -version
