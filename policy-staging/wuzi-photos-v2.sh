#!/bin/sh
# WhereWuzi screenshots v2, step 1: make blurred demo copies of the 6 real photos.
# Reads AppStore/real-photos (never changes them); writes only into build/ (git-ignored).
# First run creates a private Python env in build/venv with Pillow (system Python untouched).
# Run with: sh ~/Development/Active/Skadoodle/policy-staging/wuzi-photos-v2.sh
cd ~/Development/Active/WhereWuzi || exit 1
PY=build/venv/bin/python3
if [ ! -x "$PY" ]; then
  echo "Setting up a private Python env with Pillow (one time)..."
  python3 -m venv build/venv || { echo "Could not create build/venv"; exit 1; }
  "$PY" -m pip install --quiet pillow || { echo "Pillow install failed"; exit 1; }
fi
DEMO_CLOCK_HOUR=19 "$PY" -I AppStore/demo-photos/make_real.py AppStore/real-photos build/shots-v2/photos || exit 1
echo
echo "Done. Close-ups to check the plate blurs:"
ls build/shots-v2/photos/check-*.png
open build/shots-v2/photos
