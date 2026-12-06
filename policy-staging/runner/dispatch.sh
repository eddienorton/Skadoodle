#!/bin/bash
# Claude job runner (dispatcher). Runs as Eddie, in his login session, via a LaunchAgent.
# Claude drops a file named <job> into ~/Development/Active/Skadoodle/.runner/queue/.
# Only jobs that exist as root-owned scripts in RUNNERS are executed; anything else is ignored and logged.
# Output of each job goes to ~/Development/Active/Skadoodle/.runner/logs/<job>-<stamp>.log
RUNNERS="/Library/Application Support/ClaudeCode/runners"
BASE="$HOME/Development/Active/Skadoodle/.runner"
QUEUE="$BASE/queue"; LOGS="$BASE/logs"; LOCK="$BASE/lock"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
mkdir -p "$QUEUE" "$LOGS"
mkdir "$LOCK" 2>/dev/null || exit 0          # one job at a time; WatchPaths will fire again
trap 'rmdir "$LOCK"' EXIT
while :; do
  REQ=$(ls -1tr "$QUEUE" 2>/dev/null | head -1)
  [ -z "$REQ" ] && break
  rm -f "$QUEUE/$REQ"
  JOB=$(basename "$REQ")
  STAMP=$(date +%Y%m%d-%H%M%S)
  case "$JOB" in *[!a-z0-9-]*) echo "$STAMP rejected name: $JOB" >> "$LOGS/runner.log"; continue;; esac
  SCRIPT="$RUNNERS/$JOB.sh"
  if [ ! -f "$SCRIPT" ] || [ "$(stat -f %u "$SCRIPT")" != "0" ]; then
    echo "$STAMP unknown or not root-owned job: $JOB" >> "$LOGS/runner.log"; continue
  fi
  echo "$STAMP START $JOB" >> "$LOGS/runner.log"
  /bin/bash "$SCRIPT" > "$LOGS/$JOB-$STAMP.log" 2>&1
  RC=$?
  echo "$(date +%Y%m%d-%H%M%S) END $JOB exit=$RC log=$JOB-$STAMP.log" >> "$LOGS/runner.log"
done
