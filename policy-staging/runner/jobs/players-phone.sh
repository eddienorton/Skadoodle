#!/bin/bash
# Build Shuffleboard Ratings (maxsdad.shuffleboard-ratings, Eddie's go Dec 6) Release and install it on Eddie's iPhone (411) as an UPDATE.
# Never uninstalls. Reads only the project folder below; writes only its build/ folder.
set -o pipefail
DEV="00008140-00092C683E0A801C"
P="$HOME/Development/Archive/The Players - Shuffleboard/shuffleboard-ratings"
cd "$P" || exit 1
echo "commit: $(git log --oneline -1)"
xcodebuild -project shuffleboard-ratings.xcodeproj -scheme "Shuffleboard Players" -configuration Release \
  -destination "id=$DEV" -derivedDataPath build/dd-device -allowProvisioningUpdates build \
  2>&1 | grep -E "error:|warning: .*signing|BUILD (SUCCEEDED|FAILED)" || true
APP="$(ls -d "$P"/build/dd-device/Build/Products/Release-iphoneos/*.app 2>/dev/null | head -1)"   # product is "The Players.app"
[ -d "$APP" ] || { echo "NO APP BUILT"; exit 2; }
xcrun devicectl device install app --device "$DEV" "$APP" || { echo "INSTALL FAILED (phone locked or unplugged?)"; exit 3; }
echo "INSTALLED on iPhone (411)"
