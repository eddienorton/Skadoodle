#!/bin/sh
# WhereWuzi 1.1: run the unit tests, then the benchmarks, on the WhereWuzi Capture simulator.
# Runs in Eddie's own Terminal (no agent sandbox). Changes no app data; nothing on the iPhone.
# Logs go to ~/Development/Active/WhereWuzi/build/tests-11/ so the WhereWuzi agent can read them.
# Run with: sh ~/Development/Active/Skadoodle/policy-staging/wuzi-tests.sh
cd ~/Development/Active/WhereWuzi || exit 1
mkdir -p build/tests-11
SIM="id=DDF91781-7E68-432A-8F1A-A4F6F5EC3AC1"
STAMP=$(date +%H%M%S)

echo "== 1/2 Unit tests (a few minutes) =="
xcodebuild test -project WhereWuzi.xcodeproj -scheme WhereWuzi -destination "$SIM" \
  -derivedDataPath build/dd-11 -only-testing:WhereWuziTests -parallel-testing-enabled NO \
  -resultBundlePath "build/tests-11/unit-$STAMP.xcresult" > build/tests-11/unit-last.log 2>&1
UNIT=$?
grep -i -E "Test run with|passed after|failed after|error:|\*\* TEST" build/tests-11/unit-last.log | tail -40
echo "Unit tests exit code: $UNIT"

echo
echo "== 2/2 Benchmarks (1 year of fake history, several minutes) =="
TEST_RUNNER_WHEREWUZI_BENCH=1y xcodebuild test -project WhereWuzi.xcodeproj -scheme WhereWuzi -destination "$SIM" \
  -derivedDataPath build/dd-11 -only-testing:WhereWuziTests/Benchmarks -parallel-testing-enabled NO \
  -resultBundlePath "build/tests-11/bench-$STAMP.xcresult" > build/tests-11/bench-last.log 2>&1
BENCH=$?
grep -i -E "BENCH:|passed after|failed after|error:|\*\* TEST" build/tests-11/bench-last.log | tail -60
echo "Benchmarks exit code: $BENCH"
echo
echo "Full logs: build/tests-11/unit-last.log and bench-last.log (in WhereWuzi)"
