#!/bin/bash
# Back up YoNYC HQ + website to private GitHub (Eddie's go, Dec 6). Never force-pushes. Never commits manager/private (git-ignored) or app code.
S="$HOME/Development/Active/Skadoodle"
echo "== Skadoodle HQ files"
cd "$S" || exit 1
# 0-byte index.lock / HEAD.lock files from Sep 1 (a crashed git) block every commit; remove only locks over a day old.
find .git -maxdepth 2 -name '*.lock' -mtime +1 -print -delete
git add .gitignore CLAUDE.md docs install.sh manager policy-staging
git diff --cached --name-only | grep -q '^manager/private/' && { echo "STOPPED: private file staged"; git reset -q; exit 1; }
git diff --cached --quiet || git commit -q -m "YoNYC HQ: manager docs, runner jobs, install script (backup)"
git log --oneline -1
git push origin HEAD 2>&1 | tail -3
echo "== yonyc website"
W="$HOME/Development/Website-yonyc-deploy/site-2026-11"
cd "$W" || exit 1
git remote get-url origin > /dev/null 2>&1 || git remote add origin https://github.com/eddienorton/yonyc-website.git
git push origin --all 2>&1 | tail -3
echo "DONE"
