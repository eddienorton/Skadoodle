#!/bin/sh
# Reopens the WhereWuzi 1.1 Claude session (id printed by its /exit, Dec 4 ~2:38 AM).
# Run with: sh ~/Development/Active/Skadoodle/policy-staging/wuzi-resume.sh
cd ~/Development/Active/WhereWuzi || exit 1
exec claude --permission-mode acceptEdits --resume 7b1c5565-b9dc-4295-b952-9ed74aba9b34
