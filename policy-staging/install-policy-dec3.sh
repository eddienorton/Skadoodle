#!/bin/sh
# Dec 3 (authorized by Eddie). Three changes, nothing else:
#  1. policy: sandbox.network.allowMachLookup += "com.apple.CoreDevice.*"
#     (Claude can reach the Mac's device service: phone backups and installs, no pasting)
#  2. policy: permissions.additionalDirectories += ~/Development/Active/NYCTrivia-factory
#  3. hook guard-file-writes.py: Claude's file editor may also write in the policy's
#     project folders (additionalDirectories), not just Skadoodle. Tested: 10/10.
# Run with: sudo sh ~/Development/Active/Skadoodle/policy-staging/install-policy-dec3.sh
# Shows what it checked, asks y/n, backs both files up (.bak-dec3) before changing them.
# To undo: sudo cp each .bak-dec3 file back over the original.
STAGE="/Users/edwardbrayman/Development/Active/Skadoodle/policy-staging"
NEW="$STAGE/managed-settings.coredevice.proposed.json"
NEWHOOK="$STAGE/guard-file-writes.proposed.py"
DIR="/Library/Application Support/ClaudeCode"
CUR="$DIR/managed-settings.json"
HOOK="$DIR/hooks/guard-file-writes.py"
/usr/bin/python3 -I -m json.tool "$NEW" > /dev/null || { echo "New policy is not valid JSON - nothing changed"; exit 1; }
/usr/bin/python3 -I -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$NEWHOOK" || { echo "New hook doesn't parse - nothing changed"; exit 1; }
echo "Checking the policy change:"
/usr/bin/python3 -I -c 'import json,sys; a=json.load(open(sys.argv[1])); b=json.load(open(sys.argv[2])); a["sandbox"]["network"]["allowMachLookup"]=b["sandbox"]["network"]["allowMachLookup"]; a["permissions"]["additionalDirectories"]=b["permissions"]["additionalDirectories"]; print("  only the two expected lines differ" if a==b else "  MORE THAN EXPECTED DIFFERS - stopping"); sys.exit(0 if a==b else 1)' "$CUR" "$NEW" || exit 1
for f in "$CUR.bak-dec3" "$HOOK.bak-dec3"; do
  [ -e "$f" ] && { echo "Backup already exists, stopping so it isn't overwritten: $f"; exit 1; }
done
printf "Install the policy and the hook change? (y/n) "; read ans; [ "$ans" = "y" ] || { echo "Nothing changed."; exit 0; }
cp "$CUR" "$CUR.bak-dec3" && cp "$HOOK" "$HOOK.bak-dec3" || { echo "Could not make backups - nothing changed"; exit 1; }
cp "$NEW" "$CUR" || { echo "Policy copy failed - old policy still in place"; exit 1; }
cp "$NEWHOOK" "$HOOK" || { cp "$CUR.bak-dec3" "$CUR"; echo "Hook copy failed - restored the old policy too"; exit 1; }
chmod 644 "$CUR" "$HOOK"
echo "Installed. Backups: $CUR.bak-dec3 and $HOOK.bak-dec3"
echo "Quit and restart Claude Code for it to take effect."
