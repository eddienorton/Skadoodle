#!/bin/sh
# Commits WhereWuzi DECISIONS.md (D24, distant idea). Local commit only - nothing is pushed.
cd ~/Development/Active/WhereWuzi || exit 1
[ "$(git branch --show-current)" = "release/1.0.1" ] || { echo "Not on release/1.0.1 - nothing committed"; exit 1; }
git add docs/DECISIONS.md || exit 1
git commit -m "docs: DECISIONS.md D24 (walking vs riding, distant idea, not 1.0.1)" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" || exit 1
echo "--- anything left uncommitted (should be empty):"
git status --short
git log --oneline -1
