#!/bin/bash
# Read-only: compare the yonyc.app repo to what's live. Changes nothing.
cd "$HOME/Development/Website-yonyc-deploy/site-2026-11" || exit 1
git log --oneline -3
python3 site/tools/publish.py plan
