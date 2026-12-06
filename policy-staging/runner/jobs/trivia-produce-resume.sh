#!/bin/bash
# Trivia question factory: ingest the answered orders of the NEWEST run, then report.
# Local files only (auto-approve per Eddie's Dec 4 AI-approval decision). Publishes NOTHING.
cd "$HOME/Development/Active/NYCTrivia-factory" || exit 1
RUN=$(ls -td factory/production/runs/*/ 2>/dev/null | head -1)
[ -n "$RUN" ] || { echo "No run found"; exit 1; }
ID=$(basename "$RUN")
echo "Resuming $ID"
node factory/production/produce.mjs resume --run "$ID"
node factory/production/produce.mjs report --run "$ID"
