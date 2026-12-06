#!/bin/bash
# In My Own Words: full unit + UI suite on both simulators (Harness/full-suite.sh), on the CURRENT branch.
# Doesn't switch branches or change files except build/ outputs. Logs go to Experiment65/build/suite-*.log.
cd "$HOME/Development/Active/Experiment65" || exit 1
echo "branch: $(git branch --show-current)  commit: $(git log --oneline -1)"
[ -z "$(git status --porcelain -- App Tests UITests project.yml)" ] || echo "NOTE: uncommitted changes in app/test sources"
sh Harness/full-suite.sh
echo "DONE"
