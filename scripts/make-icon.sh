#!/usr/bin/env bash
# Builds Resources/AppIcon.icns from one of the SVG concepts in Design/icons.
# Usage: ./scripts/make-icon.sh [Design/icons/<concept>.svg]   (default: the concept named in Design/icons/CHOSEN)
set -euo pipefail
cd "$(dirname "$0")/.."

SVG="${1:-Design/icons/$(cat Design/icons/CHOSEN)}"
[[ -f "$SVG" ]] || { echo "No such SVG: $SVG" >&2; exit 1; }

WORK="$(mktemp -d)"
trap '/bin/rm -rf "$WORK"' EXIT

swiftc -O -o "$WORK/render-svg" scripts/render-svg.swift
"$WORK/render-svg" 1024 "$SVG" "$WORK/icon-1024.png"

ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
basename "$SVG" > Design/icons/CHOSEN
echo "Wrote Resources/AppIcon.icns from $SVG"
