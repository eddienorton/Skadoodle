#!/bin/bash
# WhereWuzi YouTube fix: upload the "available" film + Short, make the old "coming soon" ones Unlisted.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/youtube-wuzi-fix.sh
cd ~/Development/YoNYC-Marketing || exit 1
M=09-publishing/youtube/manifests
echo "== Signed in as:"; node tools/youtube/yt.mjs whoami
printf "Must say @YoNYCapps. Continue? y/n: "; read A; [ "$A" = "y" ] || { echo "Stopped."; exit 0; }
node tools/youtube/yt.mjs publish $M/2026-12-04-wherewuzi-someday-available-16x9.json || { echo "FAILED on new film - stopping"; exit 1; }
node tools/youtube/yt.mjs publish $M/2026-12-04-wherewuzi-someday-available-9x16.json || { echo "FAILED on new Short - stopping"; exit 1; }
node tools/youtube/yt.mjs publish $M/2026-11-27-wherewuzi-someday-16x9.json || echo "FAILED making old film Unlisted"
node tools/youtube/yt.mjs publish $M/2026-11-27-wherewuzi-someday-9x16.json || echo "FAILED making old Short Unlisted"
echo "DONE - tell Claude 'done'"
