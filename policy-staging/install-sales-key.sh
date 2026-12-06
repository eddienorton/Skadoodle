#!/bin/bash
# Moves the "Claude Sales" App Store Connect key (Finance, 773GV68L4D) from Downloads into the private key folder.
# Never prints the key's contents. Run with: bash ~/Development/Active/Skadoodle/policy-staging/install-sales-key.sh
SRC="$HOME/Downloads/AuthKey_773GV68L4D.p8"
DEST_DIR="$HOME/.appstoreconnect/private_keys"
DEST="$DEST_DIR/AuthKey_773GV68L4D.p8"
if [ -f "$DEST" ]; then echo "Already installed: $DEST"; exit 0; fi
if [ ! -f "$SRC" ]; then echo "NOT FOUND: $SRC  (check the Downloads folder for AuthKey_773GV68L4D.p8)"; exit 1; fi
mkdir -p "$DEST_DIR" && mv "$SRC" "$DEST" && chmod 600 "$DEST" && echo "Installed: $DEST (moved out of Downloads, readable only by you)"
