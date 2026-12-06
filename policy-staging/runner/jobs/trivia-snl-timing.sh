#!/bin/bash
# Trivia timing test (Eddie, Dec 5): one SNL night (5 questions), one stage per run. Stage named on line 1 of .runner/trivia-timing.txt. Local files only; publishes nothing.
cd "$HOME/Development/Active/NYCTrivia-factory" || exit 1
REQ="$HOME/Development/Active/Skadoodle/.runner/trivia-timing.txt"
[ -f "$REQ" ] || { echo "no $REQ"; exit 1; }
STAGE=$(head -1 "$REQ" | tr -cd 'a-z'); mv "$REQ" "$REQ.done-$(date +%Y%m%d-%H%M%S)"
KEYS="factory/production/snl-timing-test.keys"
echo "STAGE $STAGE at $(date +%H:%M:%S)"
case "$STAGE" in
  write) node factory/production/produce.mjs run --subjects snl --kinds write --write snl=5 --size 5 --batch snl-timing-test ;;
  qc|crosscheck|repair|recover)
    [ -f "$KEYS" ] || { echo "STOPPED: no $KEYS"; exit 1; }
    node factory/production/produce.mjs run --subjects snl --kinds "$STAGE" --select "$KEYS" --size 5 --batch snl-timing-test ;;
  *) echo "STOPPED: unknown stage '$STAGE' (write, qc, crosscheck, repair, recover)"; exit 1 ;;
esac
RC=$?
echo "Newest run folder: $(ls -td factory/production/runs/*/ | head -1)"
echo "DONE at $(date +%H:%M:%S) (exit $RC)"
exit $RC
