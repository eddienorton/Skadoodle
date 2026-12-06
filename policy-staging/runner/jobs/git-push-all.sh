#!/bin/bash
# Back up every app to its private GitHub repo: all branches + tags. Never force-pushes.
for D in WhereWuzi SimpleSubwayNYC Experiment65 NYCTrivia NearestBathroomNYC; do
  echo "== $D"
  git -C "$HOME/Development/Active/$D" push origin --all 2>&1 | tail -3
  git -C "$HOME/Development/Active/$D" push origin --tags 2>&1 | tail -2
done
echo "== yonyc site"
git -C "$HOME/Development/Website-yonyc-deploy/site-2026-11" remote -v | head -1
echo "DONE"
