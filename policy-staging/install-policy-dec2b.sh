#!/bin/sh
# Dec 2, round 2: the ONLY change from the current policy is allowUnsandboxedCommands false -> true.
# Run with: sudo sh install-policy-dec2b.sh
# Checks the new file is valid JSON, keeps a dated copy of the current policy, installs the new one.
# To undo: sudo cp the .bak-dec2b file back over managed-settings.json.
NEW="/Users/edwardbrayman/Development/Active/Skadoodle/policy-staging/managed-settings.v2.proposed.json"
CUR="/Library/Application Support/ClaudeCode/managed-settings.json"
BAK="/Library/Application Support/ClaudeCode/managed-settings.json.bak-dec2b"
/usr/bin/python3 -I -m json.tool "$NEW" > /dev/null || { echo "New policy is not valid JSON - nothing changed"; exit 1; }
[ -e "$BAK" ] && { echo "Backup already exists, stopping so it isn't overwritten: $BAK"; exit 1; }
cp "$CUR" "$BAK" || { echo "Could not back up current policy - nothing changed"; exit 1; }
cp "$NEW" "$CUR" || { echo "Copy failed - old policy still in place"; exit 1; }
echo "Installed. Previous policy saved as: $BAK"
echo "Quit and restart Claude Code for it to take effect."
