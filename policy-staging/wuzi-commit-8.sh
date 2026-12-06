#!/bin/sh
# Commits WhereWuzi 1.0.1 (8) on release/1.0.1. Local commit only - nothing is pushed.
cd ~/Development/Active/WhereWuzi || exit 1
[ "$(git branch --show-current)" = "release/1.0.1" ] || { echo "Not on release/1.0.1 - nothing committed"; exit 1; }
git add WhereWuzi.entitlements WhereWuzi.xcodeproj/project.pbxproj \
  WhereWuzi/Photos/PhotoLibrary.swift WhereWuzi/Recording/InterruptionWatchdog.swift \
  WhereWuzi/Recording/RecordingController.swift WhereWuziTests/StealthModeTests.swift \
  docs/DECISIONS.md docs/FIELD-TEST-1.0.1.md AppStore/WhereWuzi-1.0.1-submission.md || exit 1
git commit -m "1.0.1 (8): Time Sensitive interruption alert anchored to last sample, alert diagnostics, Swift 6 warnings fixed; F6 failure documented; D20-D23" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" || exit 1
echo "--- anything left uncommitted (should be empty):"
git status --short
git log --oneline -1
