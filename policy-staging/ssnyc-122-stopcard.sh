#!/bin/sh
# Reruns ONLY StopCardGlanceTests (the one 122 test whose expectation was fixed), on the iPhone simulator.
cd ~/Development/Active/SimpleSubwayNYC || exit 1
OUT="build/DD122-stopcard-$(date +%H%M%S)"
xcodebuild test -project SimpleSubwayNYC.xcodeproj -scheme SimpleSubwayNYC -configuration Debug \
  -destination "platform=iOS Simulator,id=274A485A-B64A-4371-9916-537C4E5ABBB5" \
  -derivedDataPath build/DDtest -resultBundlePath "$OUT.xcresult" \
  -only-testing:SimpleSubwayNYCTests/StopCardGlanceTests > "$OUT.log" 2>&1
grep -E "TEST (SUCCEEDED|FAILED)|' failed" "$OUT.log" | tail -10
echo "Passed: $(grep -c "' passed on" "$OUT.log")  Failed: $(grep -c "' failed on" "$OUT.log")  ($OUT.log)"
