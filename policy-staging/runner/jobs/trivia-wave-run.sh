#!/bin/bash
# Trivia question factory, Phase A (Eddie approved Dec 4 2026): create ONE wave of work orders across all subjects,
# including recover-* and write-* orders. Local files only, no network, publishes nothing.
# Each wave gets its OWN batch label: produce.mjs caps writes (120) and recoveries (40) per batch label.
cd "$HOME/Development/Active/NYCTrivia-factory" || exit 1
B="phaseA-$(date +%G-W%V)-$(date +%Y%m%d-%H%M)"
echo "Creating wave (batch $B)"
node factory/production/produce.mjs run --kinds write,qc,crosscheck,repair,recover --size 10 --batch "$B" \
  --subjects classicrock,classictv,foodie,sports,snl,nyc \
  --write classicrock=25,classictv=25,foodie=20,sports=20,snl=20,nyc=5 || { echo "RUN FAILED"; exit 1; }
echo "Newest run folder: $(ls -td factory/production/runs/*/ | head -1)"
node factory/production/produce.mjs status
