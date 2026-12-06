#!/bin/bash
# After a reboot/crash: reopens the manager (C) and every agent in its own Terminal window,
# each resuming its saved conversation. Safe to run any time; it only starts Claude sessions.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/bring-everyone-back.sh
# If a window shows a session picker instead, pick the session with that name.
A="--permission-mode acceptEdits"
osascript <<EOF
tell application "Terminal"
  do script "cd ~/Development/Active/Skadoodle && claude $A --resume c121747e-9296-49a3-a2f5-7cb6c447e7bd"
  do script "cd ~/Development/Active/WhereWuzi && claude $A --resume 7b1c5565-b9dc-4295-b952-9ed74aba9b34"
  do script "cd ~/Development/Active/SimpleSubwayNYC && claude $A --resume 'Sancho Anywhere SSNYC review'"
  do script "cd ~/Development/Active/Experiment65 && claude $A --resume experiment65-2e"
  do script "cd ~/Development/Active/NYCTrivia-factory && claude $A --resume trivia-factory"
  do script "cd ~/Development && claude $A --resume yonyc-web"
  activate
end tell
EOF
echo "Opened 6 windows: C (manager), WhereWuzi, Subway, IMOW, Trivia, web."
