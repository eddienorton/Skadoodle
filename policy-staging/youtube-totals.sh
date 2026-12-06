#!/bin/bash
# Upload the WhereWuzi Totals spotlight (film + Short), then update the channel's "What's new" row.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/youtube-totals.sh
cd ~/Development/YoNYC-Marketing || exit 1
M=09-publishing/youtube/manifests
echo "== Signed in as:"; node tools/youtube/yt.mjs whoami
printf "Must say @yonycapps. Continue? y/n: "; read A; [ "$A" = "y" ] || { echo "Stopped."; exit 0; }
node tools/youtube/yt.mjs publish $M/2026-12-04-wherewuzi-totals-16x9.json || echo "CHECK FAILED on film (see above)"
node tools/youtube/yt.mjs publish $M/2026-12-04-wherewuzi-totals-9x16.json || echo "CHECK FAILED on Short (see above)"
node tools/youtube/yt.mjs channel 09-publishing/youtube/channel.json || echo "CHANNEL UPDATE FAILED"
echo "DONE - tell Claude 'done'"
