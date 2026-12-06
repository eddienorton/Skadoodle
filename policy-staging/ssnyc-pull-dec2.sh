#!/bin/sh
# Copies Subway NYC's recordings (incl. today's Dec 2 field test) FROM the iPhone to the Mac. Read-only on the phone.
# Uses a NEW timestamped folder so no earlier backup is ever touched.
DEST="$HOME/Development/Active/SSNYC-backups/field-dec2-$(date +%Y%m%d-%H%M%S)"
if [ -e "$DEST" ]; then echo "Folder already exists - stopping so nothing is overwritten: $DEST"; exit 1; fi
mkdir -p "$DEST" || exit 1
xcrun devicectl device copy from \
  --device 00008140-00092C683E0A801C \
  --domain-type appDataContainer \
  --domain-identifier maxsdad.SimpleSubwayNYC \
  --source "Library/Application Support/JourneyLogs" \
  --destination "$DEST" || { echo "PULL FAILED"; exit 1; }
echo "Pull done: $DEST"
ls "$DEST" | wc -l
ls -t "$DEST" | head -5
