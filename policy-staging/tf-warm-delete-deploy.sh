#!/bin/bash
# Trivia Factory: keep account deletion warm (fixes the slow/failed first "Delete Account").
# Changes exactly two lines in firebase/functions/factory.js:
#   fx_deleteAccount  -> onCall(WARM, ...)              (minInstances 1)
#   fx_revokeApple    -> adds minInstances: 1 to its existing options
# Then deploys with the usual guarded script (fx_* only, verifies everything else unchanged),
# retires the approval token, and commits. Asks y/n before deploying.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/tf-warm-delete-deploy.sh
set -e
cd ~/Development/Active/NYCTrivia-factory
F=firebase/functions/factory.js
G=firebase/tools/deploy-guard.sh
TOKEN="hunzee-4fde2/fx-2026-12-03-warmdelete"

/usr/bin/python3 -I - "$F" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
a_old = "const deleteAccount = onCall(async (request) => {"
a_new = "const deleteAccount = onCall(WARM, async (request) => {"
b_old = "const revokeApple = onCall({ secrets: [appleSigninKey], serviceAccount: F.revoker, timeoutSeconds: 60, maxInstances: 5 }, async (request) => {"
b_new = "const revokeApple = onCall({ secrets: [appleSigninKey], serviceAccount: F.revoker, timeoutSeconds: 60, maxInstances: 5, minInstances: 1 }, async (request) => {"
if a_new in s and b_new in s:
    print("factory.js already has the change."); sys.exit(0)
if s.count(a_old) != 1 or s.count(b_old) != 1:
    print("factory.js doesn't look as expected - stopping, nothing changed."); sys.exit(1)
open(p, "w").write(s.replace(a_old, a_new).replace(b_old, b_new))
print("factory.js: 2 lines changed.")
PY

git --no-pager diff --stat -- "$F"
git --no-pager diff -- "$F" | grep '^[-+][^-+]'
echo
read -p "Deploy this to production (Hunzee)? (y/n) " ans
[ "$ans" = "y" ] || { echo "Not deployed. To undo the edit: git checkout -- $F"; exit 0; }

# approve exactly one deployment
grep -q "$TOKEN" "$G" || sed -i '' "s|^APPROVED=\"\(.*\)\"$|APPROVED=\"\1 $TOKEN\"|" "$G"
set +e
# ALLOW_MIN_BILL=1: Firebase requires --force when minInstances raises the minimum bill (Eddie OK'd, Dec 3)
ALLOW_MIN_BILL=1 bash firebase/tools/deploy-edition.sh factory 7T7D4NNN78
RESULT=$?
set -e
# retire the token whatever happened
sed -i '' "s| $TOKEN||" "$G"
[ $RESULT -eq 0 ] || { echo "DEPLOY DID NOT FINISH - code edit kept, token retired. Send Claude the output above."; exit 1; }

git add "$F"
git commit -m "Trivia Factory: keep account deletion warm (fx_deleteAccount, fx_revokeApple minInstances 1); deployed Dec 3, authorized by Eddie" >/dev/null
echo "Done: deployed and committed."
