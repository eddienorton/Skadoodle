#!/bin/bash
# Archive WhereWuzi (current branch, Release) and upload it to App Store Connect.
# Uploads only; does NOT submit for review. Eddie submits in App Store Connect.
set -o pipefail
P="$HOME/Development/Active/WhereWuzi"
cd "$P" || exit 1
STAMP=$(date +%Y%m%d-%H%M%S)
ARCHIVE="$P/build/archives/WhereWuzi-$STAMP.xcarchive"
OPTS="$P/build/archives/ExportOptions-upload.plist"
mkdir -p "$P/build/archives"
cat > "$OPTS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
EOF
echo "branch: $(git branch --show-current)  commit: $(git log --oneline -1)"
echo "version: $(grep -m1 'MARKETING_VERSION' WhereWuzi.xcodeproj/project.pbxproj) build: $(grep -m1 'CURRENT_PROJECT_VERSION' WhereWuzi.xcodeproj/project.pbxproj)"
xcodebuild -project WhereWuzi.xcodeproj -scheme WhereWuzi -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$ARCHIVE" -allowProvisioningUpdates archive \
  2>&1 | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" || true
[ -d "$ARCHIVE" ] || { echo "ARCHIVE FAILED"; exit 2; }
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTS" \
  -exportPath "$P/build/archives/export-$STAMP" -allowProvisioningUpdates 2>&1 | tail -15
RC=$?
[ $RC -eq 0 ] && echo "UPLOAD DONE (processing in App Store Connect takes ~10-30 min)" || echo "UPLOAD FAILED"
exit $RC
