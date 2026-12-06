#!/bin/bash
# Backs up the 4 apps that have no GitHub copy yet: WhereWuzi, Subway, IMOW, Trivia.
# BEFORE running: create 4 EMPTY PRIVATE repos at https://github.com/new (account eddienorton),
# named exactly: WhereWuzi  SimpleSubwayNYC  Experiment65  NYCTrivia
# (no README, no .gitignore, no license - completely empty).
# This script only ADDS a GitHub copy. It changes no files and no history on this Mac.
# It asks y/n before each app. Uses the same HTTPS login your Skadoodle backups already use.
# Run with: bash ~/Development/Active/Skadoodle/policy-staging/backup-to-github.sh

ROOT="$HOME/Development/Active"
APPS="WhereWuzi SimpleSubwayNYC Experiment65 NYCTrivia"

for APP in $APPS; do
  DIR="$ROOT/$APP"
  URL="https://github.com/eddienorton/$APP.git"
  echo
  echo "===== $APP ====="
  if [ ! -d "$DIR/.git" ]; then echo "Not a git repo at $DIR - skipping."; continue; fi
  EXISTING=$(git -C "$DIR" remote get-url origin 2>/dev/null)
  if [ -n "$EXISTING" ]; then
    echo "Already has a GitHub copy: $EXISTING - skipping."
    continue
  fi
  echo "Branches: $(git -C "$DIR" branch --format='%(refname:short)' | wc -l | tr -d ' ')"
  printf "Push all of $APP to $URL (private repo must already exist)? y/n: "
  read ANSWER
  if [ "$ANSWER" != "y" ]; then echo "Skipped."; continue; fi
  git -C "$DIR" remote add origin "$URL" || { echo "Could not add remote."; continue; }
  if git -C "$DIR" push origin --all && git -C "$DIR" push origin --tags; then
    echo "DONE: $APP is backed up to $URL"
  else
    echo "PUSH FAILED for $APP. Nothing on your Mac was changed. Paste this output to Claude."
    git -C "$DIR" remote remove origin
  fi
done
echo
echo "Finished."
