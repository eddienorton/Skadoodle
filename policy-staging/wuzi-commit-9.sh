#!/bin/sh
# Commits WhereWuzi 1.0.1 (9): text-only swipe-away guidance fix + build number + docs. Local commit only - nothing is pushed.
cd ~/Development/Active/WhereWuzi || exit 1
[ "$(git branch --show-current)" = "release/1.0.1" ] || { echo "Not on release/1.0.1 - nothing committed"; exit 1; }
git add WhereWuzi.xcodeproj/project.pbxproj WhereWuzi/UI/RootView.swift \
  WhereWuzi/UI/Settings/DataAndPrivacySections.swift WhereWuzi/UI/Settings/SettingsScreen.swift \
  AppStore/WhereWuzi-1.0.1-submission.md docs/DECISIONS.md docs/FIELD-TEST-1.0.1.md || exit 1
git commit -m "1.0.1 (9): swipe-away guidance matches field test (iOS usually restarts with Always); D26, F7 waived; submission sheet for build 9" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" || exit 1
echo "--- anything left uncommitted (should be empty):"
git status --short
git log --oneline -1
