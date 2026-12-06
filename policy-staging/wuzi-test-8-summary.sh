#!/bin/sh
# Read-only: prints the totals from the newest WhereWuzi build 8 test results.
cd ~/Development/Active/WhereWuzi || exit 1
R=$(ls -td build/eddie-test-1.0.1-8/Tests-*.xcresult | head -1)
echo "Results file: $R"
xcrun xcresulttool get test-results summary --path "$R" | grep -E '"(result|totalTestCount|passedTests|failedTests|skippedTests)"'
