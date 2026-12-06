#!/bin/bash
# Re-check the Totals film on YouTube and finish the channel "What's new" row. Changes nothing else.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/youtube-totals-recheck.sh
cd ~/Development/YoNYC-Marketing || exit 1
node tools/youtube/yt.mjs verify 09-publishing/youtube/manifests/2026-12-04-wherewuzi-totals-16x9.json 2>&1 | tee /tmp/yt-totals-verify.log
node tools/youtube/yt.mjs channel 09-publishing/youtube/channel.json 2>&1 | tee /tmp/yt-channel.log
echo "DONE - tell Claude 'done'"
