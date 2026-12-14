#!/bin/bash
# Pack the supplied 1024px PNG artwork into the ICNS format macOS expects.
set -euo pipefail

SOURCE="${1:?usage: build-app-icon.sh SOURCE.png OUTPUT.icns}"
OUTPUT="${2:?usage: build-app-icon.sh SOURCE.png OUTPUT.icns}"
if [ ! -f "$SOURCE" ]; then echo "icon source not found: $SOURCE" >&2; exit 1; fi
TMP="$(mktemp -d)"
ICONSET="$TMP/Namae.iconset"
RAW="$TMP/raw"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$ICONSET" "$RAW"
# Only the ten canonical iconset names belong in the directory iconutil reads; keep the
# resampled intermediates elsewhere so stricter macOS versions do not warn about extras.
for size in 16 32 64 128 256 512 1024; do
  sips --resampleHeightWidth "$size" "$size" "$SOURCE" --out "$RAW/$size.png" >/dev/null
done
for size in 16 32 128 256 512; do
  cp "$RAW/$size.png" "$ICONSET/icon_${size}x${size}.png"
  cp "$RAW/$((size * 2)).png" "$ICONSET/icon_${size}x${size}@2x.png"
done
iconutil --convert icns "$ICONSET" --output "$OUTPUT"
