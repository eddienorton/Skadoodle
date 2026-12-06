#!/bin/bash
# yonyc.app: point the WhereWuzi film/Short at the new YouTube videos, then publish.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/web-wuzi-video-ids.sh
cd ~/Development/Website-yonyc-deploy/site-2026-11 || exit 1
if [ -n "$(git status --porcelain)" ]; then echo "STOP: site repo has uncommitted changes - tell Claude."; git status --short; exit 1; fi
git am ~/Development/Active/WhereWuzi/AppStore/website-video-ids.patch || { git am --abort; echo "STOP: patch didn't apply - tell Claude."; exit 1; }
node site/build.mjs && node site/check.mjs || { echo "STOP: site checks failed - tell Claude."; exit 1; }
echo "== What will change on the live site (should be only /index.html):"
python3 site/tools/publish.py plan
printf "Publish now? y/n: "; read A; [ "$A" = "y" ] || { echo "Not published. (Patch is committed locally.)"; exit 0; }
python3 site/tools/publish.py publish
echo "DONE - tell Claude 'done'"
