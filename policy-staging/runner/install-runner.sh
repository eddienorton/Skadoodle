#!/bin/bash
# Installs the Claude job runner. Run with:
#   sudo bash ~/Development/Active/Skadoodle/policy-staging/runner/install-runner.sh
# What it does (asks y/n first):
#  1. Copies the job scripts + dispatcher into /Library/Application Support/ClaudeCode/runners (root-owned; agents can't edit them).
#  2. Creates a LaunchAgent for YOUR user that runs a job when Claude drops its name in Skadoodle/.runner/queue.
#     Jobs run as you, in your login session (so Xcode signing works). No sandbox, no password needed later.
# Remove any time:  launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.eddie.claude-runner.plist
set -e
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
U="${SUDO_USER:?run via sudo from your own account}"
UH=$(dscl . -read /Users/$U NFSHomeDirectory | awk '{print $2}')
UID_=$(id -u "$U")
SRC="$UH/Development/Active/Skadoodle/policy-staging/runner"
DST="/Library/Application Support/ClaudeCode/runners"
PLIST="$UH/Library/LaunchAgents/com.eddie.claude-runner.plist"
QUEUE="$UH/Development/Active/Skadoodle/.runner/queue"
echo "What's different from what's installed now:"
CHANGES=0
for f in "$SRC/dispatch.sh" "$SRC"/jobs/*.sh; do
  n=$(basename "$f" .sh); old="$DST/$(basename "$f")"
  if [ ! -f "$old" ]; then tag="NEW    "; elif ! cmp -s "$f" "$old"; then tag="CHANGED"; else continue; fi
  CHANGES=$((CHANGES+1))
  echo "  $tag $n: $(sed -n 2p "$f" | sed 's/^# *//')"
done
[ "$CHANGES" -eq 0 ] && echo "  nothing (all jobs already installed as-is)"
echo "(Descriptions are written by Claude. To see every changed line, answer d.)"
printf "Proceed? y/n/d: "; read A
if [ "$A" = "d" ]; then
  for f in "$SRC/dispatch.sh" "$SRC"/jobs/*.sh; do
    old="$DST/$(basename "$f")"
    if [ ! -f "$old" ]; then echo "===== NEW $(basename "$f")"; cat "$f"
    elif ! cmp -s "$f" "$old"; then echo "===== CHANGED $(basename "$f")"; diff "$old" "$f" || true; fi
  done
  printf "Proceed? y/n: "; read A
fi
[ "$A" = "y" ] || { echo "Cancelled."; exit 0; }
mkdir -p "$DST"
cp "$SRC/dispatch.sh" "$DST/dispatch.sh"
cp "$SRC"/jobs/*.sh "$DST/"
chown -R root:wheel "$DST"; chmod 755 "$DST" "$DST"/*.sh
sudo -u "$U" mkdir -p "$QUEUE" "$UH/Development/Active/Skadoodle/.runner/logs" "$UH/Library/LaunchAgents"
OLDPLIST=$(cat "$PLIST" 2>/dev/null || true)
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.eddie.claude-runner</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$DST/dispatch.sh</string></array>
  <key>WatchPaths</key><array><string>$QUEUE</string></array>
  <key>StartInterval</key><integer>60</integer>
</dict></plist>
EOF
chown "$U":staff "$PLIST"; chmod 644 "$PLIST"
# Restart the runner only if its settings changed or it isn't loaded: restarting kills a job that's mid-run.
if [ "$OLDPLIST" != "$(cat "$PLIST")" ] || ! launchctl print gui/$UID_/com.eddie.claude-runner >/dev/null 2>&1; then
  launchctl bootout gui/$UID_ "$PLIST" 2>/dev/null || true
  launchctl bootstrap gui/$UID_ "$PLIST"
fi
echo "Installed. Claude can now run: $(ls "$DST" | grep -v dispatch | sed 's/\.sh//' | tr '\n' ' ')"
