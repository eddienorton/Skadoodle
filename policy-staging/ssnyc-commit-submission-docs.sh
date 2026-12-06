#!/bin/sh
# Commits Subway NYC 2.0 submission sheet + paste files + Dec 2 field checklist. Docs only. Local commit - nothing is pushed.
cd ~/Development/Active/SimpleSubwayNYC || exit 1
[ "$(git branch --show-current)" = "release/2.0" ] || { echo "Not on release/2.0 - nothing committed"; exit 1; }
git add AppStore/2.0-submission.md AppStore/2.0-whats-new.txt AppStore/2.0-review-notes.txt Docs/2.0-field-test-dec2.md Docs/2.0-release-status.md || exit 1
git commit -m "docs: 2.0 (119) submission sheet, paste files, Dec 2 field checklist, field-tool backlog item" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" || exit 1
echo "--- left uncommitted (only xcschememanagement.plist is expected):"
git status --short
git log --oneline -1
