#!/bin/bash
# WhereWuzi 1.1.1 photo viewer (Dec 6): today's demo photos, then the PhotoViewerTests UI test + 7 screenshots
# on a throwaway simulator that the script creates and deletes itself. Simulator only; no commit, push or upload.
sh "$HOME/Development/Active/Skadoodle/policy-staging/wuzi-photos-v2.sh" || { echo "PHOTOS FAILED"; exit 1; }
sh "$HOME/Development/Active/WhereWuzi/AppStore/photo-viewer/shoot-photo-viewer.sh"
tail -15 "$HOME/Development/Active/WhereWuzi/build/photo-viewer/run-last.log"
echo "DONE"
