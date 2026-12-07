#!/bin/bash
# SIN site source: commit local changes and push to its GitHub repo. Never force-pushes.
# Refuses to push unless the GitHub repo is PRIVATE (sin.sql holds member emails).
R="$HOME/Development/Archive/SIN-code-and-db/shuffleboard-information-network"
cd "$R" || { echo "STOPPED: no $R"; exit 1; }
# No gh CLI on this Mac: ask GitHub anonymously. A public repo answers 200; a private one answers 404 to strangers.
CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 https://api.github.com/repos/eddienorton/shuffleboard-information-network)"
echo "anonymous GitHub check: HTTP $CODE (404 = private)"
[ "$CODE" = "404" ] || { echo "STOPPED: repo is not confirmed PRIVATE; nothing pushed"; exit 1; }
if git status --porcelain | grep -E '\.env$|sin-db|\.p8$|\.pem$|id_rsa|sin_oracle'; then
  echo "STOPPED: a secret-looking file would be committed"; exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
  git add -A && git commit -q -m "SIN restore Dec 6 2026: PHP 8 fixes, restored assets, FB login off, unsafe reset off, visitor counter, sponsor/ConSINtration mugs" \
    && echo "committed: $(git log --oneline -1)"
else
  echo "nothing to commit"
fi
git fetch -q origin
echo "== on GitHub but not here:"; git log --oneline HEAD..origin/main | head -20
echo "== here but not on GitHub:"; git log --oneline origin/main..HEAD | head -5
if [ -z "$(git log --oneline HEAD..origin/main)" ]; then
  git push origin --all 2>&1 | tail -3
else
  echo "NOT PUSHED: GitHub has commits this copy lacks; merge needs a decision (never force-pushed)"
fi
echo "DONE"
