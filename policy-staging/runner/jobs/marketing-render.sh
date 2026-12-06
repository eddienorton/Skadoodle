#!/bin/bash
# Render every thumbnail HTML in YoNYC-Marketing/05-thumbnails that has no matching .png yet (1280x720).
# Local files only; publishes nothing.
cd "$HOME/Development/YoNYC-Marketing" || exit 1
find 05-thumbnails -name "*.html" | while read -r H; do
  P="${H%.html}.png"
  if [ ! -f "$P" ]; then
    echo "rendering $H"
    node --experimental-websocket tools/render.mjs "$H" 1280 720 "$P" 2>&1 | tail -3
  fi
done
echo "DONE"
