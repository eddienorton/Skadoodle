#!/bin/sh
# Puts the Dec 2 policy in place. Run with: sudo sh install-policy-dec2.sh
# 1) checks the new file is valid JSON, 2) keeps a dated copy of the current policy, 3) installs the new one.
# To undo: sudo cp the .bak file back over managed-settings.json.
NEW="/Users/edwardbrayman/Development/Active/Skadoodle/policy-staging/managed-settings.PROPOSED.json"
CUR="/Library/Application Support/ClaudeCode/managed-settings.json"
BAK="/Library/Application Support/ClaudeCode/managed-settings.json.bak-20261202"
/usr/bin/python3 -I -m json.tool "$NEW" > /dev/null || { echo "New policy is not valid JSON - nothing changed"; exit 1; }
[ -e "$BAK" ] && { echo "Backup already exists, stopping so it isn't overwritten: $BAK"; exit 1; }
cp "$CUR" "$BAK" || { echo "Could not back up current policy - nothing changed"; exit 1; }
cp "$NEW" "$CUR" || { echo "Copy failed - old policy still in place"; exit 1; }
echo "Installed. Old policy saved as: $BAK"
echo "Quit and restart Claude Code for it to take effect."
