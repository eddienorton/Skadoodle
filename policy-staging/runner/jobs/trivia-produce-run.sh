#!/bin/bash
# Trivia question factory: create the NEXT NYC pilot run's work orders (local files only, no network, publishes nothing).
# Batch nyc-pilot-20261204, max 3 runs (write 30, 30, 10) per the trivia-factory plan. A counter file tracks progress.
cd "$HOME/Development/Active/NYCTrivia-factory" || exit 1
C="factory/production/.nyc-pilot-20261204.count"
N=$(cat "$C" 2>/dev/null || echo 0)
case "$N" in
  0|1) W=30 ;;
  2) W=10 ;;
  *) echo "Pilot already has 3 runs - nothing to do"; exit 0 ;;
esac
echo "Creating pilot run $((N+1)) (write nyc=$W)"
if node factory/production/produce.mjs run --subjects nyc --kinds write,qc,crosscheck,repair --size 10 --write nyc=$W --batch nyc-pilot-20261204; then
  echo $((N+1)) > "$C"
  echo "Newest run folder: $(ls -td factory/production/runs/*/ | head -1)"
else
  echo "RUN FAILED"; exit 1
fi
