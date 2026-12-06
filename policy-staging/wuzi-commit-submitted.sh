#!/bin/sh
# Commits WhereWuzi docs recording the 1.0.1 (9) submission (D27). Local commit only - nothing is pushed.
cd ~/Development/Active/WhereWuzi || exit 1
[ "$(git branch --show-current)" = "release/1.0.1" ] || { echo "Not on release/1.0.1 - nothing committed"; exit 1; }
git add AppStore/WhereWuzi-1.0.1-submission.md docs/DECISIONS.md || exit 1
git commit -m "docs: 1.0.1 (9) submitted for review Dec 1 (D27)" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" || exit 1
echo "--- anything left uncommitted (should be empty):"
git status --short
git log --oneline -1
