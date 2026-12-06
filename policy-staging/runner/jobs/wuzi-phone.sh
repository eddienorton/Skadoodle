#!/bin/bash
# Build WhereWuzi (current branch) Release and install it on Eddie's iPhone (411) as an UPDATE.
# Never uninstalls. App data stays.
set -o pipefail
DEV="00008140-00092C683E0A801C"
P="$HOME/Development/Active/WhereWuzi"
cd "$P" || exit 1
echo "branch: $(git branch --show-current)  commit: $(git log --oneline -1)"
xcodebuild -project WhereWuzi.xcodeproj -scheme WhereWuzi -configuration Release \
  -destination "id=$DEV" -derivedDataPath build/dd-device -allowProvisioningUpdates build \
  2>&1 | grep -E "error:|warning: .*signing|BUILD (SUCCEEDED|FAILED)" || true
APP="$P/build/dd-device/Build/Products/Release-iphoneos/WhereWuzi.app"
[ -d "$APP" ] || { echo "NO APP BUILT"; exit 2; }
xcrun devicectl device install app --device "$DEV" "$APP" || { echo "INSTALL FAILED (phone locked or unplugged?)"; exit 3; }
echo "INSTALLED on iPhone (411)"
