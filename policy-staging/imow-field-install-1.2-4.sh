#!/bin/sh
# Builds IMOW (TellMe) 1.2 (4), Release, and installs it OVER the existing app. Never deletes or uninstalls.
# Run imow-backup-pre-1.2-4.sh first.
cd ~/Development/Active/Experiment65 || exit 1
[ "$(git branch --show-current)" = "1.2-book" ] || { echo "Not on 1.2-book - nothing installed"; exit 1; }
[ -z "$(git status --short)" ] || { echo "Uncommitted changes - nothing installed"; exit 1; }
APP=build/fieldtest-1.2-4/Build/Products/Release-iphoneos/TellMe.app

xcodebuild build -project TellMe.xcodeproj -scheme TellMe -configuration Release \
  -destination "id=00008140-00092C683E0A801C" -derivedDataPath build/fieldtest-1.2-4 \
  -allowProvisioningUpdates -quiet || { echo "BUILD FAILED - nothing installed"; exit 1; }

PL="$APP/Info.plist"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$PL")
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$PL")
BID=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$PL")
echo "Built $BID $VERSION ($BUILD)"
[ "$VERSION" = "1.2" ] && [ "$BUILD" = "4" ] && [ "$BID" = "maxsdad.TellMe" ] || { echo "Unexpected build - nothing installed"; exit 1; }

xcrun devicectl device install app --device 00008140-00092C683E0A801C "$APP" || { echo "INSTALL REFUSED - stop. Do NOT delete the app; its data is untouched."; exit 1; }
echo "Installed IMOW 1.2 (4). Open it on the phone."
