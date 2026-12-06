#!/bin/bash
# Simple Subway NYC: unit tests + the Directions-from-bus-stop UI test, on the fix branch's worktree.
# Read-only for the app on any device: simulator only, no install on a phone, no push, no upload.
WT="$HOME/Development/Active/SimpleSubwayNYC/build/wt-dfbs"
cd "$WT" || exit 1
echo "branch: $(git rev-parse --abbrev-ref HEAD)  commit: $(git log -1 --oneline)"
[ -n "$(git status --porcelain)" ] && echo "NOTE: uncommitted changes present"
SIM_ID="9A5F470E-397C-4FD1-9C8A-01E2BBEB7781"   # "SSNYC dfbs tests", iOS 27.2 (made for this fix)
xcrun simctl boot "$SIM_ID" 2>/dev/null; xcrun simctl bootstatus "$SIM_ID" -b > /dev/null 2>&1
DD="$WT/build/dd-tests"
OUT="$WT/build/tests-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
echo "== unit tests"
xcodebuild test -project SimpleSubwayNYC.xcodeproj -scheme SimpleSubwayNYC \
  -destination "platform=iOS Simulator,id=$SIM_ID" -derivedDataPath "$DD" \
  -parallel-testing-enabled NO -only-testing:SimpleSubwayNYCTests \
  -resultBundlePath "$OUT/unit.xcresult" > "$OUT/unit.log" 2>&1
echo "unit exit: $?"
grep -E "Test run with|TEST (SUCCEEDED|FAILED)|error:|failed \(" "$OUT/unit.log" | tail -25
echo "== UI test: DirectionsFromBusStopUITests"
xcodebuild test -project SimpleSubwayNYC.xcodeproj -scheme SimpleSubwayNYC \
  -destination "platform=iOS Simulator,id=$SIM_ID" -derivedDataPath "$DD" \
  -parallel-testing-enabled NO -only-testing:SimpleSubwayNYCUITests/DirectionsFromBusStopUITests \
  -resultBundlePath "$OUT/ui.xcresult" SSNYC_INTEGRATED=INTEGRATED_20 > "$OUT/ui.log" 2>&1
echo "ui exit: $?"
grep -E "Executed [0-9]+ test|skipped|TEST (SUCCEEDED|FAILED)|error:|failed \(" "$OUT/ui.log" | tail -15
echo "logs: $OUT"
echo "DONE"
