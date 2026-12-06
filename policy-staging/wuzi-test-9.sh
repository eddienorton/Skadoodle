#!/bin/sh
# Runs WhereWuzi unit tests for 1.0.1 (9), then prints the totals. Expect: Passed, 184 passed, 0 failed, 2 skipped.
cd ~/Development/Active/WhereWuzi || exit 1
R=build/eddie-test-1.0.1-9/Tests-$(date +%H%M%S).xcresult
xcodebuild test -project WhereWuzi.xcodeproj -scheme WhereWuzi \
  -destination id=DDF91781-7E68-432A-8F1A-A4F6F5EC3AC1 -only-testing:WhereWuziTests \
  -derivedDataPath build/eddie-test-1.0.1-9/DerivedData -resultBundlePath "$R" > build/eddie-test-1.0.1-9.log 2>&1
echo "Results file: $R"
xcrun xcresulttool get test-results summary --path "$R" | grep -E '"(result|totalTestCount|passedTests|failedTests|skippedTests)"' | tail -5
