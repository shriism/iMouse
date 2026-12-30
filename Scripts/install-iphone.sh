#!/bin/sh
# Builds the iPhone app and installs it. Usage: Scripts/install-iphone.sh "<device name or identifier>"
set -eu
[ $# -eq 1 ] || { echo "Usage: $0 <device>   (list devices with: xcrun devicectl list devices)" >&2; exit 1; }
cd "$(dirname "$0")/.."
[ -d /Applications/Xcode.app ] && export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodegen generate --quiet
xcodebuild -quiet -project iPhoneMouse.xcodeproj -scheme iPhoneMouse -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/ios -allowProvisioningUpdates build
xcrun devicectl device install app --device "$1" build/ios/Build/Products/Release-iphoneos/iPhoneMouse.app
