#!/bin/bash
# READ-ONLY: list every video on the YoNYC channel and every playlist's contents. Changes nothing.
# Output is saved for Claude. Run with: bash ~/Development/Active/Skadoodle/policy-staging/youtube-list-all.sh
cd ~/Development/YoNYC-Marketing || exit 1
node tools/youtube/yt.mjs uploads 2>&1 | tee ~/Development/Active/WhereWuzi/AppStore/youtube-uploads.log
echo "DONE - tell Claude 'done'"
