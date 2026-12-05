#!/bin/zsh
# Captures the iOS App Store screenshot scenes (see Apps/iOS/ScreenshotScene.swift) on an iPhone and an
# iPad simulator into screenshots/raw/{iphone,ipad}/<scene>.png. Demo files must already be in the
# simulator's RouteFM folder (Documents/Downloads, Documents/Documents).
#
#   scripts/capture-screenshots.sh [iphone-udid] [ipad-udid]
set -euo pipefail
cd "${0:A:h}/.."

IPHONE=${1:-$(xcrun simctl list devices available | grep -m1 "iPhone 17 Pro Max" | grep -oE '[0-9A-F-]{36}')}
IPAD=${2:-$(xcrun simctl list devices available | grep -m1 "iPad Pro 13-inch" | grep -oE '[0-9A-F-]{36}')}
BUNDLE=com.redsoft.routefm
DERIVED=.build/shots
APP=$DERIVED/Build/Products/Debug-iphonesimulator/RouteFM.app
SCENES=(files ai plan mac servers)

xcodebuild -project RouteFM.xcodeproj -scheme RouteFM-iOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath $DERIVED \
  -skipPackagePluginValidation build CODE_SIGNING_ALLOWED=NO -quiet

for pair in iphone:$IPHONE ipad:$IPAD; do
  kind=${pair%%:*}; udid=${pair#*:}
  out=screenshots/raw/$kind
  mkdir -p $out
  xcrun simctl boot $udid 2>/dev/null || true
  xcrun simctl install $udid $APP
  xcrun simctl status_bar $udid override --time 9:41 --batteryState charged --batteryLevel 100 \
    --cellularBars 4 --wifiBars 3 --dataNetwork wifi
  xcrun simctl ui $udid appearance light
  for scene in $SCENES; do
    xcrun simctl terminate $udid $BUNDLE 2>/dev/null || true
    SIMCTL_CHILD_ROUTEFM_SCREENSHOT_SCENE=$scene xcrun simctl launch $udid $BUNDLE \
      -AppleLanguages "(en-GB)" -AppleLocale en_GB >/dev/null
    /bin/sleep 4   # thumbnails load asynchronously
    xcrun simctl io $udid screenshot --type=png $out/$scene.png >/dev/null 2>&1
    echo "$out/$scene.png"
  done
done
