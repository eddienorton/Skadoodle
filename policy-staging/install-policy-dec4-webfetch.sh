#!/bin/sh
# Dec 4 (Eddie: Trivia question factory). ONE change, nothing else:
#   policy: permissions.allow += "WebFetch"   (Claude agents may READ web pages to source/check facts)
# It reads pages only; it can't post, log in, or download into your folders. All write/delete rules are unchanged.
# Run with: sudo sh ~/Development/Active/Skadoodle/policy-staging/install-policy-dec4-webfetch.sh
# Shows the change, asks y/n, backs up first (.bak-dec4). Undo: sudo cp the .bak-dec4 file back over the original.
DIR="/Library/Application Support/ClaudeCode"
CUR="$DIR/managed-settings.json"
BAK="$CUR.bak-dec4"
[ -e "$BAK" ] && { echo "Backup already exists, stopping so it isn't overwritten: $BAK"; exit 1; }
NEW=$(mktemp)
/usr/bin/python3 -I -c '
import json,sys
p=json.load(open(sys.argv[1]))
allow=p["permissions"]["allow"]
if "WebFetch" in allow: print("WebFetch already allowed - nothing to do"); sys.exit(2)
allow.append("WebFetch")
json.dump(p,open(sys.argv[2],"w"),indent=2)
print("Change: permissions.allow gains \"WebFetch\". Allow list will be:")
for a in allow: print("   ",a)
' "$CUR" "$NEW"
RC=$?; [ $RC -eq 2 ] && exit 0; [ $RC -eq 0 ] || { echo "Could not prepare the change - nothing changed"; exit 1; }
printf "Install this change? (y/n) "; read ans; [ "$ans" = "y" ] || { echo "Nothing changed."; rm -f "$NEW"; exit 0; }
cp "$CUR" "$BAK" || { echo "Could not back up - nothing changed"; exit 1; }
cp "$NEW" "$CUR" && chmod 644 "$CUR" || { cp "$BAK" "$CUR"; echo "Copy failed - old policy restored"; exit 1; }
rm -f "$NEW"
echo "Installed. Backup: $BAK"
echo "The Trivia agent must be restarted to pick it up (Claude will tell you how)."
