#!/bin/bash
# WhereWuzi: upload all branches to GitHub, then delete the 4 rejected slide folders.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/wuzi-push-cleanup.sh
cd ~/Development/Active/WhereWuzi || exit 1
echo "== Uploading to GitHub =="
git push origin --all && echo "PUSH OK" || echo "PUSH FAILED"
echo "== Deleting old rejected slide folders =="
cd AppStore || exit 1
rmdir screenshots-1.1 2>/dev/null
rm -r screenshots-1.1-20261204-082735 screenshots-1.1-20261204-084603 screenshots-1.1-20261204-090408 && echo "CLEANUP OK"
ls -d screenshots-*
