#!/bin/bash
# Build In My Own Words (current branch) Release and install it on Eddie's iPhone (411) as an UPDATE.
# Never uninstalls; the app's stories and recordings stay on the phone.
set -o pipefail
DEV="00008140-00092C683E0A801C"
P="$HOME/Development/Active/Experiment65"
cd "$P" || exit 1
echo "branch: $(git branch --show-current)  commit: $(git log --oneline -1)"
# 1. Back up the app's Documents (stories, settings, original recordings, photos) BEFORE anything else.
BK="$P/build/phone-backup-before-install-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BK" || exit 4
xcrun devicectl device copy from --device "$DEV" --domain-type appDataContainer \
  --domain-identifier maxsdad.TellMe --source Documents --destination "$BK" \
  || { echo "BACKUP FAILED (phone locked or unplugged?) - NOT installing"; exit 4; }
CAF=$(find "$BK" -name "*.caf" | wc -l | tr -d ' ')
FILES=$(find "$BK" -type f | wc -l | tr -d ' ')
[ -n "$(find "$BK" -name stories.json)" ] || { echo "BACKUP HAS NO stories.json - NOT installing"; exit 4; }
[ "$CAF" -ge 33 ] || { echo "BACKUP HAS ONLY $CAF recordings (expected >= 33) - NOT installing"; exit 4; }
(cd "$BK" && find . -type f ! -name SHA256SUMS -print0 | xargs -0 shasum -a 256 > SHA256SUMS && shasum -a 256 -c --quiet SHA256SUMS) \
  || { echo "BACKUP CHECKSUMS DID NOT VERIFY - NOT installing"; exit 4; }
chmod -R a-w "$BK"
echo "BACKUP OK: $FILES files, $CAF recordings -> $BK"
# 2. Build and install as an update.
xcodebuild -project TellMe.xcodeproj -scheme TellMe -configuration Release \
  -destination "id=$DEV" -derivedDataPath build/dd-device -allowProvisioningUpdates build \
  2>&1 | grep -E "error:|warning: .*signing|BUILD (SUCCEEDED|FAILED)" || true
APP="$P/build/dd-device/Build/Products/Release-iphoneos/TellMe.app"
[ -d "$APP" ] || { echo "NO APP BUILT"; exit 2; }
xcrun devicectl device install app --device "$DEV" "$APP" || { echo "INSTALL FAILED (phone locked or unplugged?)"; exit 3; }
echo "INSTALLED on iPhone (411)"
