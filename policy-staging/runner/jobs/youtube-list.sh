#!/bin/bash
# Run the YouTube steps listed in YoNYC-Marketing/09-publishing/youtube/youtube-queue.txt, one per line:
#   whoami
#   publish 09-publishing/youtube/manifests/<name>.json
#   channel
#   channel-check
# Anything else is skipped. ALWAYS checks first that the signed-in channel is @YoNYCapps, and stops if not.
# Manager queues this only on Eddie's go. The queue file is snapshotted first, then read.
cd "$HOME/Development/YoNYC-Marketing" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
Q="09-publishing/youtube/youtube-queue.txt"
[ -f "$Q" ] || { echo "no $Q"; exit 1; }
SNAP="$Q.done-$(date +%Y%m%d-%H%M%S)"
mv "$Q" "$SNAP" || exit 1
WHO=$(node tools/youtube/yt.mjs whoami 2>&1)
echo "whoami: $WHO"
echo "$WHO" | grep -qi "@yonycapps" || { echo "STOPPED: not signed in as @YoNYCapps"; exit 2; }
while read -r CMD ARG || [ -n "$CMD" ]; do
  case "$CMD" in
    ""|"#"*) continue;;
    whoami) continue;;
    publish)
      case "$ARG" in
        09-publishing/youtube/manifests/*.json) ;;
        *) echo "SKIPPED (bad manifest path): $ARG"; continue;;
      esac
      case "$ARG" in *..*|*[!A-Za-z0-9._/-]*) echo "SKIPPED (bad characters): $ARG"; continue;; esac
      [ -f "$ARG" ] || { echo "SKIPPED (missing): $ARG"; continue; }
      echo "== publish $ARG"
      node tools/youtube/yt.mjs publish "$ARG" 2>&1 | tail -15;;
    verify)
      case "$ARG" in
        09-publishing/youtube/manifests/*.json) ;;
        *) echo "SKIPPED (bad manifest path): $ARG"; continue;;
      esac
      case "$ARG" in *..*|*[!A-Za-z0-9._/-]*) echo "SKIPPED (bad characters): $ARG"; continue;; esac
      [ -f "$ARG" ] || { echo "SKIPPED (missing): $ARG"; continue; }
      echo "== verify $ARG"
      node tools/youtube/yt.mjs verify "$ARG" 2>&1 | tail -20;;
    channel)
      echo "== channel"
      node tools/youtube/yt.mjs channel 09-publishing/youtube/channel.json 2>&1 | tail -20;;
    channel-check)
      echo "== channel-check"
      node tools/youtube/yt.mjs channel-check 09-publishing/youtube/channel.json 2>&1 | tail -30;;
    *) echo "SKIPPED (unknown step): $CMD $ARG";;
  esac
done < "$SNAP"
echo "DONE"
