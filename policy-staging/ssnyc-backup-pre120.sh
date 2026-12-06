#!/bin/sh
# Copies Subway NYC's recordings FROM the iPhone to the Mac before installing 120. Read-only on the phone.
# Uses a NEW timestamped folder so no earlier backup is ever touched. Keep the phone unlocked while it runs.
DEST="$HOME/Development/Active/SSNYC-backups/pre-120-$(date +%Y%m%d-%H%M%S)"
if [ -e "$DEST" ]; then echo "Folder already exists - stopping so nothing is overwritten: $DEST"; exit 1; fi
mkdir -p "$DEST" || exit 1
xcrun devicectl device copy from \
  --device 00008140-00092C683E0A801C \
  --domain-type appDataContainer \
  --domain-identifier maxsdad.SimpleSubwayNYC \
  --source "Library/Application Support/JourneyLogs" \
  --destination "$DEST" || { echo "BACKUP FAILED - do not install 120 yet"; exit 1; }
echo "Backup done: $DEST"
ls "$DEST" | wc -l
