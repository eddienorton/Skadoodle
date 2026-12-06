#!/bin/bash
# YouTube "only the best posted": unlist the original IMOW film + Short, then rebuild the channel lists
# (WhereWuzi → new film; drop old cuts from every playlist), then check what a signed-out viewer sees.
# Videos are never deleted. Output saved for Claude. Run with: bash ~/Development/Active/Skadoodle/policy-staging/youtube-best-posted.sh
cd ~/Development/YoNYC-Marketing || exit 1
M=09-publishing/youtube/manifests
LOG=~/Development/Active/WhereWuzi/AppStore/youtube-best-posted.log
{
node tools/youtube/yt.mjs publish $M/2026-11-28-in-my-own-words-history-16x9.json || echo "FAILED unlisting IMOW v1 film"
node tools/youtube/yt.mjs publish $M/2026-11-28-in-my-own-words-history-9x16.json || echo "FAILED unlisting IMOW v1 Short"
echo "== CHANNEL"
node tools/youtube/yt.mjs channel 09-publishing/youtube/channel.json || echo "CHANNEL FAILED"
echo "== CHANNEL-CHECK"
node tools/youtube/yt.mjs channel-check 09-publishing/youtube/channel.json || echo "CHANNEL-CHECK FAILED"
} 2>&1 | tee "$LOG"
echo "DONE - tell Claude 'done'"
