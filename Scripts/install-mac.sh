#!/bin/sh
# Builds the Mac app and puts it in /Applications.
set -eu
cd "$(dirname "$0")/.."
[ -d /Applications/Xcode.app ] && export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodegen generate --quiet
xcodebuild -quiet -project iMouse.xcodeproj -scheme iMouseMac -configuration Release \
  -derivedDataPath build/mac -allowProvisioningUpdates build
# Only the installed copy: matching by name would also kill one being run from Xcode or the Simulator.
pkill -f "^/Applications/iMouse.app/" || true
rm -rf /Applications/iMouse.app
ditto build/mac/Build/Products/Release/iMouse.app /Applications/iMouse.app
open /Applications/iMouse.app
