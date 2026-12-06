#!/bin/sh
# WhereWuzi 1.1: photos -> screenshots -> unit tests + benchmarks, one after another.
# Each step writes its own log, which Claude reads. Just say "done" when it finishes.
# Run with: sh ~/Development/Active/Skadoodle/policy-staging/wuzi-shots-and-tests.sh
echo "== A: photos =="
sh ~/Development/Active/Skadoodle/policy-staging/wuzi-photos-v2.sh || echo "PHOTOS FAILED"
echo "== B: screenshots =="
sh ~/Development/Active/WhereWuzi/AppStore/reshoot-1.1.sh || echo "RESHOOT FAILED"
echo "== C: tests =="
sh ~/Development/Active/Skadoodle/policy-staging/wuzi-tests.sh || echo "TESTS FAILED"
echo "== ALL DONE: tell Claude 'done' =="
