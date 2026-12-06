#!/bin/bash
# In My Own Words YouTube swap: upload the "available" film + Short, unlist the coming-soon pair,
# update the channel lists, and re-check the Totals film. Output is saved for Claude (no pasting needed).
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/youtube-imow-available.sh
cd ~/Development/YoNYC-Marketing || exit 1
M=09-publishing/youtube/manifests
LOG=~/Development/Active/WhereWuzi/AppStore/youtube-imow-available.log
{
echo "== Signed in as:"; node tools/youtube/yt.mjs whoami
} 2>&1 | tee "$LOG"
printf "Must say @yonycapps. Continue? y/n: "; read A; [ "$A" = "y" ] || { echo "Stopped."; exit 0; }
{
node tools/youtube/yt.mjs publish $M/2026-12-04-in-my-own-words-history-available-16x9.json || echo "CHECK FAILED (film)"
node tools/youtube/yt.mjs publish $M/2026-12-04-in-my-own-words-history-available-9x16.json || echo "CHECK FAILED (Short)"
node tools/youtube/yt.mjs publish $M/2026-11-29-in-my-own-words-history-v6-16x9.json || echo "FAILED unlisting old film"
node tools/youtube/yt.mjs publish $M/2026-11-29-in-my-own-words-history-v6-9x16.json || echo "FAILED unlisting old Short"
echo "== CHANNEL"
node tools/youtube/yt.mjs channel 09-publishing/youtube/channel.json || echo "CHANNEL FAILED"
echo "== TOTALS VERIFY"
node tools/youtube/yt.mjs verify $M/2026-12-04-wherewuzi-totals-16x9.json || echo "TOTALS VERIFY FAILED"
} 2>&1 | tee -a "$LOG"
echo ""
echo "DONE. Last step is yours: in YouTube Studio, open the TWO new In My Own Words videos"
echo "(film + Short) -> Show more -> AI use -> YES -> Save. Then tell Claude 'done'."
