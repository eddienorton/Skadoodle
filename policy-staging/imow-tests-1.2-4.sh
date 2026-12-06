#!/bin/sh
# Runs IMOW's full test suite on the simulators. Expect: iOS 27.2 passed 108 failed 0; iOS 17.4 passed 105 failed 0 skipped 3.
cd ~/Development/Active/Experiment65 || exit 1
[ "$(git branch --show-current)" = "1.2-book" ] || { echo "Not on 1.2-book - tests not run (branch not switched automatically)"; exit 1; }
sh Harness/full-suite.sh
