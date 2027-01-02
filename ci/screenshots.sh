#!/usr/bin/env bash
# Builds one app for the simulator, then opens its screens on pretend data and saves pictures in
# screenshots/. Use: ci/screenshots.sh Treasurr|PaulsTV
# The app is built before the simulator boots: together they starve each other.
set -euo pipefail
app=$1
case $app in
  Treasurr)
    id=com.pbordjadze.treasurr plist=Treasurr/Info.plist
    light="home library movie requests downloads livetv lock" dark="home movie livetv" ;;
  PaulsTV)
    id=com.pbordjadze.paulstv plist=Family/Info.plist
    light="home title livetv find" dark="home title livetv" ;;
esac
step() { echo "$(date +%T) $*"; }
limit() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }  # macOS has no `timeout`
export SIMCTL_CHILD_SCREENSHOT_SERVER=http://127.0.0.1:8099
mkdir -p screenshots
# Plain HTTP to this same machine; only in this throwaway copy of the project.
/usr/libexec/PlistBuddy -c 'Add :NSAppTransportSecurity dict' \
  -c 'Add :NSAppTransportSecurity:NSAllowsArbitraryLoads bool true' "$plist"
step "build $app"
xcodebuild build -project Treasurr.xcodeproj -scheme "$app" -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build-sim -quiet \
  CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO
python3 ci/pretend-server.py > screenshots/server.log 2>&1 &
trap 'kill %1' EXIT

# A new phone on the newest iOS that runs an iPhone Pro: the runner image's own ones can hang, and
# the very newest iOS there may only run one special device.
read -r type runtime < <(python3 -c '
import json, re, subprocess
def sim(kind): return json.loads(subprocess.check_output(["xcrun", "simctl", "list", kind, "-j"]))[kind]
every = sim("devicetypes")
ios = [r for r in sim("runtimes") if r["platform"] == "iOS" and r["isAvailable"]]
for r in sorted(ios, key=lambda r: [int(n) for n in r["version"].split(".")], reverse=True):
    pros = [t for t in r.get("supportedDeviceTypes") or every if re.fullmatch(r"iPhone \d+ Pro", t["name"])]
    if pros:
        print(max(pros, key=lambda t: int(t["name"].split()[1]))["identifier"], r["identifier"])
        break
')
step "boot $type $runtime"
phone=$(xcrun simctl create Pictures "$type" "$runtime")
limit 480 xcrun simctl bootstatus "$phone" -b > /dev/null
step booted
limit 60 xcrun simctl status_bar "$phone" override --time 9:41 --batteryLevel 100 --batteryState charged || true
limit 180 xcrun simctl install "$phone" "build-sim/Build/Products/Debug-iphonesimulator/$app.app"
step installed
limit 120 xcrun simctl launch "$phone" "$id" > /dev/null || true
sleep 20  # the first launch is slow

missing=0
shoot() {  # look, screens...
  local look=$1 screen file tries; shift
  for screen in "$@"; do
    file=screenshots/$app-$screen-$look.png
    SIMCTL_CHILD_SCREENSHOT_SCREEN=$screen SIMCTL_CHILD_SCREENSHOT_LOOK=$look \
      limit 90 xcrun simctl launch --terminate-running-process "$phone" "$id" > /dev/null || true
    for tries in 1 2 3 4 5; do
      sleep 6
      limit 60 xcrun simctl io "$phone" screenshot "$file" 2> /dev/null || true
      # An empty page is a small file: give it longer.
      [[ -f $file && $(stat -f %z "$file") -gt 150000 ]] && break
    done
    step "$file, try $tries"
    [[ -f $file ]] || missing=1
  done
}
shoot light $light
shoot dark $dark
exit $missing
