#!/bin/bash
# Capture README screenshots of the switcher in demo mode (made-up windows, so
# no real window titles end up in the repo). Needs the plugin installed and
# enabled, plus grim, ImageMagick (magick) and jq.
#
# Usage: scripts/screenshots.sh
set -euo pipefail

cd "$(dirname "$0")/.."
id=$(jq -r .id manifest.json)
out=docs/screenshots
mkdir -p "$out"

for tool in grim magick jq hyprctl omarchy-shell; do
  command -v "$tool" >/dev/null || { echo "screenshots: missing $tool" >&2; exit 1; }
done

# A solid colour behind the card, keyed out afterwards to leave just the card.
key="#ff00ff"
monitor=$(hyprctl monitors -j | jq -r '.[] | select(.focused) | .name')

# Park the pointer at the left edge of this monitor, clear of the card, and put
# it back afterwards. Staying on the same monitor keeps the overlay here.
cursor=$(hyprctl cursorpos)
read -r park_x park_y mask_w mask_y1 mask_y2 < <(hyprctl monitors -j | jq -r '.[] | select(.focused) |
  "\(.x + 4) \((.y + .height / .scale / 2) | floor) \((80 * .scale) | floor) \((.height / 2 - 20 * .scale) | floor) \((.height / 2 + 80 * .scale) | floor)"')
move_cursor() { hyprctl dispatch "hl.dsp.cursor.move({ x = $1, y = $2 })" >/dev/null 2>&1 || true; }

# Work outside the plugin folder: the shell reloads a plugin whenever a file in
# its folder changes, which would tear the overlay down mid-capture.
work=$(mktemp -d)
trap 'rm -rf "$work"; omarchy-shell -q shell hide "$id" >/dev/null 2>&1 || true; move_cursor "${cursor%,*}" "${cursor#*, }"' EXIT
move_cursor "$park_x" "$park_y"

shoot() {
  local name=$1 payload=$2
  omarchy-shell -q shell summon "$id" "$payload"
  sleep 0.8
  grim -o "$monitor" "$work/raw.png"
  omarchy-shell -q shell hide "$id"

  # Refuse anything that isn't the demo: without the keyed backdrop filling
  # most of the screen, the capture would show the real desktop.
  local keyed
  keyed=$(magick "$work/raw.png" -fuzz 12% -fill white -opaque "$key" -fill black +opaque white \
    -format '%[fx:mean]' info:)
  if ! awk -v k="$keyed" 'BEGIN { exit !(k > 0.5) }'; then
    echo "screenshots: $name did not show the demo backdrop; discarded (is the plugin enabled and up to date?)" >&2
    exit 1
  fi

  # Paint over the parked pointer (the card never reaches the far left edge).
  magick "$work/raw.png" -fill "$key" -draw "rectangle 0,$mask_y1 $mask_w,$mask_y2" \
    -fuzz 12% -transparent "$key" -trim +repage \
    -bordercolor none -border 24 "$work/$name.png"
  sleep 0.4
}

shoot switcher   "{\"demo\":true,\"layout\":\"list\",\"index\":1,\"backdrop\":\"$key\"}"
shoot filter     "{\"demo\":true,\"layout\":\"list\",\"filter\":\"ghostty\",\"backdrop\":\"$key\"}"
shoot thumbnails "{\"demo\":true,\"layout\":\"thumbnails\",\"index\":1,\"backdrop\":\"$key\"}"

# Copy in last: this changes the plugin folder and so reloads the plugin.
cp "$work/switcher.png" "$work/filter.png" "$work/thumbnails.png" "$out/"
echo "wrote $out/switcher.png $out/filter.png $out/thumbnails.png"
