#!/bin/bash
# update-test-sockets.sh: DRAFT FOR REVIEW
#
# Refreshes sandbox.network.allowUnixSockets in the managed Claude Code policy
# with the EXACT current testmanagerd socket path of each designated test
# simulator. No wildcards, no directories: one literal socket path per simulator.
#
# Install (root-owned, so no agent or user-level process can alter it):
#   sudo cp update-test-sockets.sh "/Library/Application Support/ClaudeCode/"
#   sudo chown root:wheel "/Library/Application Support/ClaudeCode/update-test-sockets.sh"
#   sudo chmod 755 "/Library/Application Support/ClaudeCode/update-test-sockets.sh"
# Run (after a Mac reboot, or when an agent reports the socket moved):
#   sudo "/Library/Application Support/ClaudeCode/update-test-sockets.sh"
# Then restart the agent sessions.
#
# The simulator list lives HERE, inside the root-owned script, not in a
# separate user-writable config file. Editing it requires sudo.

set -euo pipefail

POLICY="/Library/Application Support/ClaudeCode/managed-settings.json"
BACKUP_DIR="/Library/Application Support/ClaudeCode/backups"

# Designated test simulators, one per line: UDID  # app
SIMULATORS=(
  "274A485A-B64A-4371-9916-537C4E5ABBB5"   # SimpleSubwayNYC (iPhone 17 Pro)
  "66E68328-C3F5-44ED-822D-BE78743755B3"   # IMOW (Experiment65, iOS 27.2)
  "BD164D67-4C07-42C0-B86C-2590515DCC55"   # IMOW (Experiment65-iOS17, iOS 17.4)
  "DDF91781-7E68-432A-8F1A-A4F6F5EC3AC1"   # WhereWuzi (WhereWuzi Capture, iOS 27.2)
)

UUID_RE='^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$'
# Newer simulator runtimes put the socket under /private/var/tmp, older ones
# (e.g. iOS 17.4) under /private/tmp. Both are allowed, but only this exact
# testmanagerd socket filename, never a whole directory.
SOCK_RE='^/private/(var/)?tmp/com\.apple\.launchd\.[A-Za-z0-9]+/com\.apple\.testmanagerd\.unix-domain\.socket$'

[ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
USER_NAME="${SUDO_USER:?run via sudo from your own account}"
USER_UID="$(id -u "$USER_NAME")"
[ -f "$POLICY" ] || { echo "Policy not found: $POLICY"; exit 1; }

as_user() { sudo -u "$USER_NAME" "$@"; }

PATHS=()
for UDID in "${SIMULATORS[@]}"; do
  [[ "$UDID" =~ $UUID_RE ]] || { echo "Bad UDID: $UDID"; exit 1; }
  # Boot if needed (boot only; never erase/delete). "already booted" is fine.
  as_user xcrun simctl boot "$UDID" 2>/dev/null || true
  as_user xcrun simctl bootstatus "$UDID" -b >/dev/null
  SOCK="$(as_user xcrun simctl getenv "$UDID" TESTMANAGERD_SIM_SOCK)"
  # Strict validation before anything reaches the policy:
  [[ "$SOCK" =~ $SOCK_RE ]]          || { echo "Unexpected path for $UDID: $SOCK"; exit 1; }
  [ -S "$SOCK" ] && [ ! -L "$SOCK" ] || { echo "Not a real socket: $SOCK"; exit 1; }
  [ "$(stat -f %u "$SOCK")" = "$USER_UID" ] || { echo "Socket not owned by $USER_NAME: $SOCK"; exit 1; }
  echo "$UDID -> $SOCK"
  PATHS+=("$SOCK")
done

mkdir -p "$BACKUP_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
cp -p "$POLICY" "$BACKUP_DIR/managed-settings.json.$STAMP"
echo "Backup: $BACKUP_DIR/managed-settings.json.$STAMP"

TMP="$(mktemp "/Library/Application Support/ClaudeCode/.managed-settings.XXXXXX")"
# Change ONLY sandbox.network.allowUnixSockets; every other key is untouched.
/usr/bin/python3 -I -S - "$POLICY" "$TMP" "${PATHS[@]}" <<'PY'
import json, sys
src, dst, paths = sys.argv[1], sys.argv[2], sys.argv[3:]
d = json.load(open(src))
d["sandbox"]["network"]["allowUnixSockets"] = paths
open(dst, "w").write(json.dumps(d, indent=2) + "\n")
json.load(open(dst))  # re-parse: refuse to install invalid JSON
PY

chown root:wheel "$TMP"; chmod 644 "$TMP"
diff "$POLICY" "$TMP" || true
mv "$TMP" "$POLICY"
echo "Updated. Restart the agent sessions to apply."
