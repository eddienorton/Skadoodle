#!/bin/bash
# Simple Subway NYC 2.0: re-record only take S7 (directions + journey), overwriting the existing S7 video.
# Local files only; uploads nothing. Staged Dec 4 2026 after the -storeLook fix for the journey-mode debug badges.
cd "$HOME/Development/Active/SimpleSubwayNYC" || exit 1
echo "== Re-take S7"
REDO=1 sh Tools/StoreShots/takes.sh S7
echo "== Output"
ls -la build/marketing-2.0/take20-S7-*.mov 2>/dev/null
echo "DONE"
