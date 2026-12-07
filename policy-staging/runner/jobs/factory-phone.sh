#!/bin/bash
# Trivia Factory (maxsdad.TriviaFactory, Eddie's go Dec 6): run the app's unit tests, then build the production scheme
# Release and install it on Eddie's iPhone (411) as an UPDATE. Never uninstalls, uploads or submits.
# Reads only the project folder below; writes only its build/ folders.
set -o pipefail
DEV="00008140-00092C683E0A801C"
P="$HOME/Development/Active/NYCTrivia-factory"
cd "$P" || exit 1
echo "commit: $(git log --oneline -1)"
echo "== unit tests (simulator)"
xcodebuild test -project NYCTrivia.xcodeproj -scheme NYCTrivia \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' -only-testing:NYCTriviaTests \
  -derivedDataPath build/tf-tests 2>&1 | grep -E "error:|failed|✘|Executed [0-9]+ tests|Test run with|\*\* TEST" | head -60 || true
echo "== device build"
xcodebuild -project NYCTrivia.xcodeproj -scheme "Trivia Factory (iPhone, production)" -configuration Release \
  -destination "id=$DEV" -derivedDataPath build/tf-phone -allowProvisioningUpdates build \
  2>&1 | grep -E "error:|warning: .*signing|BUILD (SUCCEEDED|FAILED)" || true
APP="$(ls -d "$P"/build/tf-phone/Build/Products/Release-iphoneos/*.app 2>/dev/null | head -1)"
[ -d "$APP" ] || { echo "NO APP BUILT"; exit 2; }
xcrun devicectl device install app --device "$DEV" "$APP" || { echo "INSTALL FAILED (phone locked or unplugged?)"; exit 3; }
echo "INSTALLED on iPhone (411): $(basename "$APP")"
