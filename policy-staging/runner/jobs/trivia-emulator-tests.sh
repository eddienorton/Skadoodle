#!/bin/bash
# Trivia Factory backend tests on the LOCAL Firebase emulator (default list + approval-flag). No production access, no deploy.
cd "$HOME/Development/Active/NYCTrivia-factory" || exit 1
export PATH="/opt/homebrew/opt/openjdk/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
java -version 2>&1 | head -1
bash firebase/tests/run-tests.sh approval-flag.unit.test.mjs 2>&1 | tail -60
echo "exit: ${PIPESTATUS[0]}"
