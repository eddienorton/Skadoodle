#!/bin/sh
# Copies IMOW (TellMe) Documents FROM the iPhone to the Mac before installing 1.2 (4).
# Read-only on the phone. New timestamped folder, made read-only, with SHA256SUMS. Originals are never touched.
DEST="$HOME/Development/Active/Experiment65/build/phone-backup-before-1.2-4-$(date +%Y%m%d-%H%M%S)"
if [ -e "$DEST" ]; then echo "Folder already exists - stopping so nothing is overwritten: $DEST"; exit 1; fi
mkdir -p "$DEST" || exit 1
xcrun devicectl device copy from \
  --device 00008140-00092C683E0A801C \
  --domain-type appDataContainer \
  --domain-identifier maxsdad.TellMe \
  --source Documents \
  --destination "$DEST" || { echo "BACKUP FAILED - do not install 1.2 (4) yet"; exit 1; }
cd "$DEST" || exit 1
find . -type f ! -name SHA256SUMS -exec shasum -a 256 {} + > SHA256SUMS
chmod -R a-w "$DEST"
echo "Backup done: $DEST"
echo "Files:"; find . -type f ! -name SHA256SUMS | wc -l
echo "Recordings (.caf):"; find . -name '*.caf' | wc -l
