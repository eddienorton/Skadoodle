#!/bin/sh
# Copies today's ride recordings + marks FROM the iPhone to the Mac. Read-only on the phone.
# Uses a NEW folder so the pre-ride backup (field-116-dec1) is never touched.
DEST="$HOME/Development/Active/SSNYC-backups/field-116-ride-dec1-$(date +%H%M%S)"
if [ -e "$DEST" ]; then echo "Folder already exists - stopping so nothing is overwritten: $DEST"; exit 1; fi
mkdir -p "$DEST" || exit 1
xcrun devicectl device copy from \
  --device 00008140-00092C683E0A801C \
  --domain-type appDataContainer \
  --domain-identifier maxsdad.SimpleSubwayNYC \
  --source "Library/Application Support/JourneyLogs" \
  --destination "$DEST" || exit 1
echo "Ride recordings copied:"
ls "$DEST" | wc -l
