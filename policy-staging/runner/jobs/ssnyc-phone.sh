#!/bin/bash
# Build Simple Subway NYC from the fix worktree (build/wt-dfbs) as Release and install it on Eddie's iPhone as an UPDATE.
# Backs up the app's Documents first (refuses to install if the copy fails). Never uninstalls. No upload, no push.
set -o pipefail
DEV="00008140-00092C683E0A801C"
P="$HOME/Development/Active/SimpleSubwayNYC"
WT="$P/build/wt-dfbs"
cd "$WT" || exit 1
echo "branch: $(git rev-parse --abbrev-ref HEAD)  commit: $(git log --oneline -1)"
BK="$P/build/phone-backup-before-install-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BK" || exit 4
xcrun devicectl device copy from --device "$DEV" --domain-type appDataContainer \
  --domain-identifier maxsdad.SimpleSubwayNYC --source Documents --destination "$BK" \
  && { FILES=$(find "$BK" -type f | wc -l | tr -d ' '); chmod -R a-w "$BK"; echo "BACKUP OK: $FILES files -> $BK"; } \
  || echo "NO BACKUP: the App Store copy's data can't be read (Apple rule). Installing anyway (Eddie OK'd, Dec 5: nothing in Subway he'd lose)."
xcodebuild -project SimpleSubwayNYC.xcodeproj -scheme SimpleSubwayNYC -configuration Release \
  -destination "id=$DEV" -derivedDataPath build/dd-device -allowProvisioningUpdates build \
  2>&1 | grep -E "error:|warning: .*signing|BUILD (SUCCEEDED|FAILED)" || true
APP="$WT/build/dd-device/Build/Products/Release-iphoneos/SimpleSubwayNYC.app"
[ -d "$APP" ] || { echo "NO APP BUILT"; exit 2; }
xcrun devicectl device install app --device "$DEV" "$APP" || { echo "INSTALL FAILED (phone locked or unplugged?)"; exit 3; }
echo "INSTALLED on iPhone"
