#!/bin/sh
# Copies Subway NYC's recordings off Eddie's iPhone into a new dated folder
# in ~/Development/Active/SSNYC-backups. Read-only on the phone.
# Run with: sh ~/Development/Active/Skadoodle/policy-staging/backup-phone.sh
cd ~/Development/Active/SSNYC-backups || exit 1
DEST="pre-appstore-$(date +%Y%m%d-%H%M)"
mkdir -p "$DEST"
xcrun devicectl device copy from \
  --device 00008140-00092C683E0A801C \
  --domain-type appDataContainer \
  --domain-identifier maxsdad.SimpleSubwayNYC \
  --source "Library/Application Support/JourneyLogs" \
  --destination "$DEST"
echo "Files backed up: $(ls "$DEST" | wc -l)   (folder: $DEST)"
