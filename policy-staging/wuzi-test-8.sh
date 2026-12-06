#!/bin/sh
# Runs WhereWuzi unit tests for 1.0.1 (8) on the simulator. Expect 184 passed, 2 skipped.
cd ~/Development/Active/WhereWuzi || exit 1
xcodebuild test -project WhereWuzi.xcodeproj -scheme WhereWuzi \
  -destination id=DDF91781-7E68-432A-8F1A-A4F6F5EC3AC1 -only-testing:WhereWuziTests \
  -derivedDataPath build/eddie-test-1.0.1-8/DerivedData \
  -resultBundlePath build/eddie-test-1.0.1-8/Tests-$(date +%H%M%S).xcresult 2>&1 | tail -25
