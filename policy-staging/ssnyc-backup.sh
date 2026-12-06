#!/bin/sh
# Copies Subway NYC's recordings FROM the iPhone to the Mac. Read-only on the phone; nothing on the phone changes.
DEST="$HOME/Development/Active/SSNYC-backups/field-116-dec1"
mkdir -p "$DEST" || exit 1
xcrun devicectl device copy from \
  --device 00008140-00092C683E0A801C \
  --domain-type appDataContainer \
  --domain-identifier maxsdad.SimpleSubwayNYC \
  --source "Library/Application Support/JourneyLogs" \
  --destination "$DEST" || exit 1
echo "Recordings copied:"
ls "$DEST" | wc -l
