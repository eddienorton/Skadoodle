#!/bin/bash
# Simple Subway NYC 2.0 trailer takes (simulator screen recordings). Local files only; uploads nothing.
# Optional take name via the queue file isn't supported: runs the 1-minute S1 check first, then all takes if it passed.
cd "$HOME/Development/Active/SimpleSubwayNYC" || exit 1
echo "== S1 check"
sh Tools/StoreShots/takes.sh S1 || { echo "S1 FAILED - stopping"; exit 1; }
echo "== All takes"
sh Tools/StoreShots/takes.sh
echo "== Output"
ls -la build/marketing-2.0/*.mov 2>/dev/null
echo "DONE"
