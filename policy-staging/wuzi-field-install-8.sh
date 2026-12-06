#!/bin/sh
# Builds WhereWuzi 1.0.1 (8), Release (Time Sensitive alert), and installs it OVER the existing app.
# Installing over the app keeps its data. It never deletes or uninstalls anything.
cd ~/Development/Active/WhereWuzi || exit 1
[ "$(git branch --show-current)" = "release/1.0.1" ] || { echo "Not on release/1.0.1 - nothing installed"; exit 1; }
[ -z "$(git status --short)" ] || { echo "Uncommitted changes - run the commit first. Nothing installed."; exit 1; }
APP=build/DDfield101-8/Build/Products/Release-iphoneos/WhereWuzi.app

xcodebuild build -project WhereWuzi.xcodeproj -scheme WhereWuzi -configuration Release \
  -destination "platform=iOS,id=00008140-00092C683E0A801C" -derivedDataPath build/DDfield101-8 \
  -allowProvisioningUpdates -quiet || { echo "BUILD FAILED - nothing installed"; exit 1; }

BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Info.plist")
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Info.plist")
echo "Built $VERSION ($BUILD)"
[ "$BUILD" = "8" ] && [ "$VERSION" = "1.0.1" ] || { echo "Unexpected version - nothing installed"; exit 1; }

xcrun devicectl device install app --device 00008140-00092C683E0A801C "$APP" || { echo "INSTALL REFUSED - stop. Do NOT delete the app; its data is untouched."; exit 1; }
echo "Installed WhereWuzi 1.0.1 (8). Open WhereWuzi on the phone."
