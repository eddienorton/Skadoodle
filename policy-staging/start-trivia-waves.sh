#!/bin/bash
# Opens a FRESH Trivia "wave worker" Claude session (new web-search budget) in its own Terminal window.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/start-trivia-waves.sh
osascript <<'EOF'
tell application "Terminal"
  do script "cd ~/Development/Active/NYCTrivia-factory && claude --permission-mode acceptEdits -n trivia-waves 'You are the Trivia wave worker. Your manager is the session skadoodle-19 (message it with SendMessage). Read STATUS.md and Editorial/staging/PILOT_REPORT.md in this repo. Then answer the work orders in the NEWEST folder under factory/production/runs/ that still lack results, with NEW subagents (at most 12 at once), following that run AGENTS.md and the independence rules. Never run produce.mjs yourself, never publish or deploy. When every order has a result, tell skadoodle-19.'"
  activate
end tell
EOF
echo "Started trivia-waves in a new Terminal window."
