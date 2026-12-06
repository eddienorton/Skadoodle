#!/bin/bash
# Render the "available" end-card versions of the Trivia and IMOW trailers. Local files only; uploads nothing.
cd "$HOME/Development/YoNYC-Marketing/studio" || exit 1
npm run render:trivia-v3-available 2>&1 | tail -5
npm run render:imow-v6-available 2>&1 | tail -5
echo "DONE"
