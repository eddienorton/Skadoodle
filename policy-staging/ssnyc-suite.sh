#!/bin/sh
# SimpleSubwayNYC 2.0 (116) full Debug test suite. Read-and-test only; writes only into the project's build/ folder.
cd ~/Development/Active/SimpleSubwayNYC || exit 1
xcrun simctl bootstatus 274A485A-B64A-4371-9916-537C4E5ABBB5 -b || exit 1
xcodebuild test -project SimpleSubwayNYC.xcodeproj -scheme SimpleSubwayNYC -configuration Debug \
  -destination "platform=iOS Simulator,id=274A485A-B64A-4371-9916-537C4E5ABBB5" \
  -derivedDataPath build/DDtest -resultBundlePath build/DD116-full.xcresult 2>&1 \
  | tee build/DD116-full.log | tail -40
