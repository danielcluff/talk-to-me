#!/usr/bin/env bash
# Render the social SVGs to 2x PNGs (macOS + Swift/WebKit only; optional).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
GRAPHS="$HERE/graphs"
RENDER="$HERE/render_svg.swift"

render() {
  local name="$1" w="$2" h="$3"
  swift "$RENDER" "$GRAPHS/$name.svg" "$GRAPHS/$name.png" "$w" "$h"
  echo "rendered graphs/$name.png"
}

render "00-overview" 1600 1380
render "01-synthesis-time" 1600 1000
render "02-real-time-factor" 1600 1000
render "03-frontend-overhead" 1600 1000
render "04-binary-size-and-method" 1600 1000
