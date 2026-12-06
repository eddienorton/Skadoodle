#!/bin/sh
# Builds Subway NYC 2.0 (122) field-test variant (recorder + mark button + Pretend I'm here) and installs it OVER the existing app.
# Installing over the app keeps its data. Run ssnyc-backup-pre122.sh first.
cd ~/Development/Active/SimpleSubwayNYC || exit 1
[ "$(git branch --show-current)" = "release/2.0" ] || { echo "Not on release/2.0 - nothing installed"; exit 1; }
APP=build/DDfield122/Build/Products/Release-iphoneos/SimpleSubwayNYC.app

xcodebuild build -project SimpleSubwayNYC.xcodeproj -scheme SimpleSubwayNYC -configuration Release \
  -destination "platform=iOS,id=00008140-00092C683E0A801C" -derivedDataPath build/DDfield122 \
  -allowProvisioningUpdates SSNYC_FIELD=FIELD_RECORDING -quiet || { echo "BUILD FAILED - nothing installed"; exit 1; }

BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Info.plist")
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Info.plist")
echo "Built $VERSION ($BUILD)"
[ "$BUILD" = "122" ] && [ "$VERSION" = "2.0" ] || { echo "Unexpected version - nothing installed"; exit 1; }

xcrun devicectl device install app --device 00008140-00092C683E0A801C "$APP" || { echo "INSTALL FAILED - stop, do not delete the app"; exit 1; }
echo "Installed 2.0 (122) field build. Open Subway NYC on the phone."
