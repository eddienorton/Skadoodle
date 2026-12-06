#!/bin/bash
# yonyc.app: add the Totals spotlight video to the WhereWuzi page, then publish.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/web-totals-video.sh
cd ~/Development/Website-yonyc-deploy/site-2026-11 || exit 1
if [ -n "$(git status --porcelain)" ]; then echo "STOP: site repo has uncommitted changes - tell Claude."; git status --short; exit 1; fi
git apply ~/Development/Active/WhereWuzi/AppStore/website-totals-video.patch || { echo "STOP: patch didn't apply - tell Claude."; exit 1; }
node site/build.mjs && node site/check.mjs || { echo "STOP: checks failed - tell Claude. (Claude will undo just this patch with: git apply -R <patch>)"; exit 1; }
git add -A && git commit -q -m "WhereWuzi: Totals spotlight video on /wherewuzi/; README release row for 1796411124839000" && echo "committed"
echo "== What will change on the live site (expect /wherewuzi/index.html, /assets/site.css, + 3 new files):"
python3 site/tools/publish.py plan
printf "Publish now? y/n: "; read A; [ "$A" = "y" ] || { echo "Not published (committed locally)."; exit 0; }
python3 site/tools/publish.py publish
echo "DONE - tell Claude 'done'"
