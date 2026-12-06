#!/bin/sh
# Sets Trivia Factory's launch date in production (Day 1 = that date, all topics).
# Writes one setting only (fx_config/calendar); players/answers/leaderboards untouched.
# Run with: sh ~/Development/Active/Skadoodle/policy-staging/tf-launch-date.sh 2026-12-03
# No date given = today in New York.
DAY="${1:-$(TZ=America/New_York date +%Y-%m-%d)}"
cd ~/Development/Active/NYCTrivia-factory || exit 1
node factory/release/calendar.mjs set "$DAY" \
  --schedule factory --production \
  --apply --authorized-by "Eddie"
echo
node factory/release/calendar.mjs show --production | head -2
