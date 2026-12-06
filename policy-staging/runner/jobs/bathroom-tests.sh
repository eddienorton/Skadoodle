#!/bin/bash
# Nearest Bathroom NYC (Dec 6, 1.1.1): unit tests + 2 simulator screenshots (tray half-dragged, prev/next arrows).
# Simulator only: no phone, no commit, no push, no upload. Output in NearestBathroomNYC/build/check-<time>/.
P="$HOME/Development/Active/NearestBathroomNYC"
cd "$P" || exit 1
echo "branch: $(git rev-parse --abbrev-ref HEAD)  commit: $(git log -1 --oneline)"
[ -n "$(git status --porcelain)" ] && echo "NOTE: uncommitted changes present"
SIM_ID="2BCE1DFB-8640-4BC5-B02F-7A2F336354A8"   # iPhone 18 Pro, iOS 27.2
BUNDLE="maxsdad.NearestBathroomNYC"
xcrun simctl boot "$SIM_ID" 2>/dev/null; xcrun simctl bootstatus "$SIM_ID" -b > /dev/null 2>&1
DD="$P/build/dd-check"
OUT="$P/build/check-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
echo "== unit tests"
xcodebuild test -project NearestBathroomNYC.xcodeproj -scheme NearestBathroomNYC \
  -destination "platform=iOS Simulator,id=$SIM_ID" -derivedDataPath "$DD" \
  -parallel-testing-enabled NO -resultBundlePath "$OUT/unit.xcresult" > "$OUT/unit.log" 2>&1
echo "unit exit: $?"
grep -E "Executed [0-9]+ test|TEST (SUCCEEDED|FAILED)|error:|failed \(" "$OUT/unit.log" | tail -20
echo "== screenshots (Debug build)"
xcodebuild build -project NearestBathroomNYC.xcodeproj -scheme NearestBathroomNYC -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM_ID" -derivedDataPath "$DD" > "$OUT/build.log" 2>&1
echo "build exit: $?"
APP=$(ls -d "$DD"/Build/Products/Debug-iphonesimulator/*.app | head -1)
[ -d "$APP" ] || { echo "STOPPED: no .app built (see $OUT/build.log)"; exit 2; }
xcrun simctl install "$SIM_ID" "$APP"
xcrun simctl location "$SIM_ID" set 40.7359,-73.9911 2>/dev/null   # Union Square
xcrun simctl privacy "$SIM_ID" grant location "$BUNDLE" 2>/dev/null
xcrun simctl terminate "$SIM_ID" "$BUNDLE" 2>/dev/null
xcrun simctl launch "$SIM_ID" "$BUNDLE" > /dev/null; sleep 8
xcrun simctl io "$SIM_ID" screenshot "$OUT/01-arrows.png" > /dev/null 2>&1 && echo "01-arrows.png"
xcrun simctl terminate "$SIM_ID" "$BUNDLE" 2>/dev/null
xcrun simctl launch "$SIM_ID" "$BUNDLE" -ScreenshotTray half > /dev/null; sleep 8
xcrun simctl io "$SIM_ID" screenshot "$OUT/02-tray-half.png" > /dev/null 2>&1 && echo "02-tray-half.png"
xcrun simctl terminate "$SIM_ID" "$BUNDLE" 2>/dev/null
echo "logs: $OUT"
echo "DONE"
