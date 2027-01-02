#!/usr/bin/env bash
# Builds both apps for the simulator, then opens each screen on pretend data and saves pictures
# in screenshots/. Everything is built before the simulator boots: together they starve each other.
set -euo pipefail
export SIMCTL_CHILD_SCREENSHOT_SERVER=http://127.0.0.1:8099
mkdir -p screenshots
# Plain HTTP to this same machine; only in this throwaway copy of the project.
for plist in Treasurr/Info.plist Family/Info.plist; do
  /usr/libexec/PlistBuddy -c 'Add :NSAppTransportSecurity dict' -c 'Add :NSAppTransportSecurity:NSAllowsArbitraryLoads bool true' "$plist"
done
for app in Treasurr PaulsTV; do
  xcodebuild build -project Treasurr.xcodeproj -scheme "$app" -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build-sim -quiet \
    CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES ARCHS=arm64
done
python3 ci/pretend-server.py > server.log 2>&1 &
trap 'kill %1' EXIT
phone=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [d for r, ds in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in ds if d["name"].startswith("iPhone")]
print(next((d for d in phones if d["name"].endswith("Pro")), phones[-1])["udid"])')
xcrun simctl boot "$phone"
xcrun simctl bootstatus "$phone" -b > /dev/null
xcrun simctl status_bar "$phone" override --time 9:41 --batteryLevel 100 --batteryState charged || true
shoot() {  # app, bundle id, look, screens...
  local app=$1 id=$2 look=$3; shift 3
  xcrun simctl ui "$phone" appearance "$look"
  for screen in "$@"; do
    SIMCTL_CHILD_SCREENSHOT_SCREEN=$screen xcrun simctl launch --terminate-running-process "$phone" "$id" > /dev/null
    sleep 7
    xcrun simctl io "$phone" screenshot "screenshots/$app-$screen-$look.png" 2> /dev/null
  done
}
xcrun simctl install "$phone" build-sim/Build/Products/Debug-iphonesimulator/Treasurr.app
xcrun simctl install "$phone" build-sim/Build/Products/Debug-iphonesimulator/PaulsTV.app
xcrun simctl launch "$phone" com.pbordjadze.treasurr > /dev/null; sleep 15  # the first launch is slow
shoot Treasurr com.pbordjadze.treasurr light home library movie requests downloads livetv lock
shoot PaulsTV com.pbordjadze.paulstv light home title livetv find
shoot Treasurr com.pbordjadze.treasurr dark home movie livetv
shoot PaulsTV com.pbordjadze.paulstv dark home title livetv
cat server.log
