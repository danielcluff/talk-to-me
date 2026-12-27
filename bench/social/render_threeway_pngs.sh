#!/usr/bin/env bash
# Render the three-way benchmark SVGs to 2x PNGs (macOS + Swift/WebKit only).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GRAPHS="$HERE/graphs-threeway"
RENDER="$HERE/render_svg.swift"
render() {
  local name="$1" w="$2" h="$3"
  swift "$RENDER" "$GRAPHS/$name.svg" "$GRAPHS/$name.png" "$w" "$h"
  echo "rendered graphs-threeway/$name.png"
}
render "00-overview" 1600 1470
render "01-synthesis-time" 1600 1000
render "02-realtime-factor" 1600 1060
render "03-first-sound-warmup" 1600 1000
render "04-app-shell-package" 1600 1000
render "05-memory-tradeoffs" 1600 1000
render "06-m4-battery-synthesis" 1600 1000
