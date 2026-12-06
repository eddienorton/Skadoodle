#!/bin/sh
# Commits WhereWuzi docs: F6 passed (build 8), D25 (1.0 live since Nov 28, Path B), submission sheet. Local commit only - nothing is pushed.
cd ~/Development/Active/WhereWuzi || exit 1
[ "$(git branch --show-current)" = "release/1.0.1" ] || { echo "Not on release/1.0.1 - nothing committed"; exit 1; }
git add AppStore/WhereWuzi-1.0.1-submission.md docs/DECISIONS.md docs/FIELD-TEST-1.0.1.md docs/VERIFICATION.md || exit 1
git commit -m "docs: F6 passed (build 8); D25 1.0 live since Nov 28, Path B; submission sheet for 1.0.1 (8)" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" || exit 1
echo "--- anything left uncommitted (should be empty):"
git status --short
git log --oneline -1
