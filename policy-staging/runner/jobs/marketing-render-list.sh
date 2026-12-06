#!/bin/bash
# Render the studio videos listed in YoNYC-Marketing/studio/render-queue.txt (one npm script name per line).
# Only names of the form render:<letters-digits-dashes> are run. Local files only; uploads nothing.
cd "$HOME/Development/YoNYC-Marketing/studio" || exit 1
Q="render-queue.txt"
[ -f "$Q" ] || { echo "no $Q"; exit 1; }
SNAP="$Q.done-$(date +%Y%m%d-%H%M%S)"
mv "$Q" "$SNAP" || exit 1          # snapshot first: lines added during this run go to a new queue file
while read -r NAME || [ -n "$NAME" ]; do   # also reads a last line with no trailing newline
  case "$NAME" in
    render:*) ;;
    *) [ -n "$NAME" ] && echo "SKIPPED (not render:*): $NAME"; continue;;
  esac
  case "${NAME#render:}" in *[!a-z0-9-]*|"") echo "SKIPPED (bad name): $NAME"; continue;; esac
  echo "== npm run $NAME"
  npm run "$NAME" 2>&1 | tail -5
done < "$SNAP"
echo "DONE"
