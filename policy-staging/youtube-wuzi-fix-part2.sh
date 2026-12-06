#!/bin/bash
# Part 2 of the WhereWuzi YouTube fix. The new film is ALREADY up (8HAMLUMcMxQ) - do NOT re-run part 1.
# This uploads the new Short, then makes the old film + Short Unlisted. Doesn't stop on the AI-disclosure check.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/youtube-wuzi-fix-part2.sh
cd ~/Development/YoNYC-Marketing || exit 1
M=09-publishing/youtube/manifests
node tools/youtube/yt.mjs publish $M/2026-12-04-wherewuzi-someday-available-9x16.json
node tools/youtube/yt.mjs publish $M/2026-11-27-wherewuzi-someday-16x9.json
node tools/youtube/yt.mjs publish $M/2026-11-27-wherewuzi-someday-9x16.json
echo "DONE - tell Claude 'done'"
