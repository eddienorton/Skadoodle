#!/bin/bash
# yonyc.app, one publish: (1) WhereWuzi Totals video section, (2) In My Own Words → live with App Store link,
# (3) IMOW film → the new "available" version. Builds, checks, commits, shows the plan, asks y/n, publishes.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/web-imow-live.sh
cd ~/Development/Website-yonyc-deploy/site-2026-11 || exit 1
if [ -n "$(git status --porcelain)" ]; then echo "STOP: site repo has uncommitted changes - tell Claude."; git status --short; exit 1; fi
P=~/Development/Active/WhereWuzi/AppStore
for F in website-totals-video.patch website-imow-live.patch website-imow-film.patch; do
  if git apply --check "$P/$F" 2>/dev/null; then
    git apply "$P/$F" && echo "applied $F" || { echo "STOP: $F failed - tell Claude"; exit 1; }
  else
    echo "skipped $F (already applied or doesn't fit) - tell Claude if unexpected"
  fi
done
node site/build.mjs && node site/check.mjs || { echo "STOP: checks failed - tell Claude"; exit 1; }
git add -A && git commit -q -m "WhereWuzi Totals spotlight; In My Own Words live (1.2) with App Store link and available film; record Dec 4 removal of single-topic trivia apps" && echo "committed"
echo "== What will change on the live site:"
python3 site/tools/publish.py plan
printf "Publish now? y/n: "; read A; [ "$A" = "y" ] || { echo "Not published (committed locally)."; exit 0; }
python3 site/tools/publish.py publish
echo "DONE - tell Claude 'done'"
