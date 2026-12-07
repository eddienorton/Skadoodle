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
  players) P="$HOME/Development/Archive/The Players - Shuffleboard/shuffleboard-ratings"; PROJ=shuffleboard-ratings.xcodeproj; SCHEME="Shuffleboard Players"
           COMMIT_MSG="Shuffleboard Ratings 1.0.1: SIN server moved to sin.yonyc.app, ratings newest-first, list opens in rating order";;
  # factory (Eddie's go Dec 7): Trivia Factory 1.1.1 to TestFlight to stage only; submitted after 1.1 launches, on Eddie's go.
  # Built from a fresh detached worktree pinned at f61b871 (app code == 2a256a1, the build Eddie tested), so the main
  # checkout's uncommitted content/QC work is never touched. Version comes from overrides: 1.1.1 (2). Nothing is committed.
  factory) R="$HOME/Development/Active/NYCTrivia-factory"; WT="$R/build/wt-tf111"; PIN=f61b871
           if [ ! -d "$WT" ]; then git -C "$R" worktree add --detach "$WT" "$PIN" || { echo "STOPPED: worktree add failed"; exit 1; }; fi
           [ "$(git -C "$WT" rev-parse --short=7 HEAD)" = "$PIN" ] || { echo "STOPPED: $WT is not at $PIN"; exit 1; }
           P="$WT"; PROJ=NYCTrivia.xcodeproj; SCHEME="Trivia Factory (iPhone, production)"
           XC_OVERRIDES=(MARKETING_VERSION=1.1.1 CURRENT_PROJECT_VERSION=2);;
  *) echo "STOPPED: unknown app '$APP' (allowed: imow, ssnyc, bathroom, players, factory)"; exit 1;;
esac
cd "$P" || exit 1
# players only (Eddie's go Dec 6): commit the reviewed release changes first; .gitignore keeps build/ and xcuserdata out.
if [ -n "${COMMIT_MSG:-}" ] && [ -n "$(git status --porcelain)" ]; then
  git ls-files --others --exclude-standard | grep -E '(^|/)build/|\.xcarchive|xcuserdata' && { echo "STOPPED: build files would be committed"; exit 1; }
  git add -A && git commit -q -m "$COMMIT_MSG" && echo "committed: $(git log --oneline -1)"
fi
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
[ -n "${XC_OVERRIDES[*]:-}" ] && echo "overrides: ${XC_OVERRIDES[*]}"
xcodebuild -project "$PROJ" -scheme "$SCHEME" -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$ARCHIVE" -allowProvisioningUpdates archive ${XC_OVERRIDES[@]+"${XC_OVERRIDES[@]}"} \
  2>&1 | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" || true
[ -d "$ARCHIVE" ] || { echo "ARCHIVE FAILED"; exit 2; }
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTS" \
  -exportPath "$OUT/export-$STAMP" -allowProvisioningUpdates 2>&1 | tail -15
RC=$?
[ $RC -eq 0 ] && echo "UPLOAD DONE (processing in App Store Connect takes ~10-30 min)" || echo "UPLOAD FAILED"
exit $RC
