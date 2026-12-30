#!/bin/sh
# Builds the Mac app and puts it in /Applications.
set -eu
cd "$(dirname "$0")/.."
[ -d /Applications/Xcode.app ] && export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodegen generate --quiet
xcodebuild -quiet -project iPhoneMouse.xcodeproj -scheme iPhoneMouseMac -configuration Release \
  -derivedDataPath build/mac -allowProvisioningUpdates build
pkill -x iPhoneMouse || true
rm -rf /Applications/iPhoneMouse.app
ditto build/mac/Build/Products/Release/iPhoneMouse.app /Applications/iPhoneMouse.app
open /Applications/iPhoneMouse.app
