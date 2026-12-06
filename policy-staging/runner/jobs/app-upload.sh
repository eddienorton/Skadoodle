#!/bin/bash
# Archive ONE app (Release) and upload it to App Store Connect; the app is named on the first line of .runner/upload-app.txt.
# Allowed: imow (Experiment65, current branch), ssnyc (SimpleSubwayNYC fix worktree build/wt-dfbs) or bathroom (NearestBathroomNYC, current branch). Uploads only; Eddie submits.
set -o pipefail
REQ="$HOME/Development/Active/Skadoodle/.runner/upload-app.txt"
[ -f "$REQ" ] || { echo "no $REQ"; exit 1; }
APP=$(head -1 "$REQ" | tr -cd 'a-z'); mv "$REQ" "$REQ.done-$(date +%Y%m%d-%H%M%S)"
case "$APP" in
  imow)  P="$HOME/Development/Active/Experiment65"; PROJ=TellMe.xcodeproj; SCHEME=TellMe;;
  ssnyc) P="$HOME/Development/Active/SimpleSubwayNYC/build/wt-dfbs"; PROJ=SimpleSubwayNYC.xcodeproj; SCHEME=SimpleSubwayNYC;;
  bathroom) P="$HOME/Development/Active/NearestBathroomNYC"; PROJ=NearestBathroomNYC.xcodeproj; SCHEME=NearestBathroomNYC;;
  *) echo "STOPPED: unknown app '$APP' (allowed: imow, ssnyc, bathroom)"; exit 1;;
esac
cd "$P" || exit 1
[ -n "$(git status --porcelain)" ] && { echo "STOPPED: uncommitted changes in $P"; exit 1; }
STAMP=$(date +%Y%m%d-%H%M%S)
OUT="$P/build/archives"; mkdir -p "$OUT"
ARCHIVE="$OUT/$SCHEME-$STAMP.xcarchive"; OPTS="$OUT/ExportOptions-upload.plist"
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
echo "app: $APP  branch: $(git rev-parse --abbrev-ref HEAD)  commit: $(git log --oneline -1)"
grep -m1 'MARKETING_VERSION' "$PROJ/project.pbxproj"; grep -m1 'CURRENT_PROJECT_VERSION' "$PROJ/project.pbxproj"
xcodebuild -project "$PROJ" -scheme "$SCHEME" -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$ARCHIVE" -allowProvisioningUpdates archive \
  2>&1 | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" || true
[ -d "$ARCHIVE" ] || { echo "ARCHIVE FAILED"; exit 2; }
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTS" \
  -exportPath "$OUT/export-$STAMP" -allowProvisioningUpdates 2>&1 | tail -15
RC=$?
[ $RC -eq 0 ] && echo "UPLOAD DONE (processing in App Store Connect takes ~10-30 min)" || echo "UPLOAD FAILED"
exit $RC
