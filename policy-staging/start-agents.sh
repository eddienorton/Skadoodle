#!/bin/bash
# Opens 2 new Terminal windows, each starting a Claude agent with its brief.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/start-agents.sh
B="$HOME/Development/Active/Skadoodle/policy-staging/briefs"
osascript <<EOF
tell application "Terminal"
  do script "cd ~/Development && claude -n yonyc-web 'Read and follow $B/web-marketing.md. Start with its First task.'"
  do script "cd ~/Development/Active/NYCTrivia-factory && claude -n trivia-factory 'Read and follow $B/trivia.md. Start with step 1.'"
  activate
end tell
EOF
echo "Started yonyc-web and trivia-factory in 2 new Terminal windows."
