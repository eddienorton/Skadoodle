#!/bin/bash
# Record the WhereWuzi Totals spotlight takes (throwaway simulator; never touches DDF91781).
# Stamps the CC0 trip photos first if any are present. Local files only; uploads nothing.
P="$HOME/Development/Active/WhereWuzi"
cd "$P" || exit 1
if ls AppStore/totals-video/cc0-photos/*.jpg >/dev/null 2>&1; then
  build/venv/bin/python3 -I AppStore/totals-video/stamp_photos.py || echo "PHOTO STAMP FAILED"
else
  echo "NOTE: no CC0 photos yet - recording without trip photos"
fi
sh AppStore/totals-video/record-totals.sh
echo "DONE log: build/totals-video/record-last.log"
