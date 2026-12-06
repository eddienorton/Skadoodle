#!/bin/sh
# WhereWuzi 1.1: run the benchmarks (1 year of synthetic history) on the WhereWuzi Capture sim.
# Run AFTER the agent's unit-test run, while that simulator is still booted. Changes no app data.
# Run with: sh ~/Development/Active/Skadoodle/policy-staging/wuzi-bench.sh
cd ~/Development/Active/WhereWuzi || exit 1
mkdir -p build/tests-11
TEST_RUNNER_WHEREWUZI_BENCH=1y xcodebuild test \
  -project WhereWuzi.xcodeproj -scheme WhereWuzi \
  -destination "id=DDF91781-7E68-432A-8F1A-A4F6F5EC3AC1" \
  -derivedDataPath build/dd-11 \
  -only-testing:WhereWuziTests/Benchmarks \
  -parallel-testing-enabled NO \
  -resultBundlePath "build/tests-11/bench-$(date +%H%M%S).xcresult" 2>&1 | tee build/tests-11/bench-last.log | grep -i -E "BENCH:|passed|failed|error:" | tail -60
echo
echo "Full log: ~/Development/Active/WhereWuzi/build/tests-11/bench-last.log"
