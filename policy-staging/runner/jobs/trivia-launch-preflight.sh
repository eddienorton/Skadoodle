#!/bin/bash
# Trivia Factory launch preflight: READ-ONLY check of production (fx_config/calendar, fx_schedule, etc.).
# Writes only a local report. Changes nothing in Firebase.
cd "$HOME/Development/Active/NYCTrivia-factory" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
mkdir -p factory/release/reports
OUT="factory/release/reports/launch-preflight-$(date +%Y-%m-%d-%H%M).md"
node factory/release/launch-preflight.mjs --out "$OUT"
RC=$?
echo "report: $OUT"
tail -40 "$OUT" 2>/dev/null
exit $RC
