#!/usr/bin/env bash
# Render the M1 social SVGs to 2x PNGs (macOS + Swift/WebKit only).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
GRAPHS="$HERE/graphs-m1"
RENDER="$HERE/render_svg.swift"

render() {
  local name="$1" w="$2" h="$3"
  swift "$RENDER" "$GRAPHS/$name.svg" "$GRAPHS/$name.png" "$w" "$h"
  echo "rendered graphs-m1/$name.png"
}

render "m1-00-overview" 1600 1380
render "m1-01-synthesis-time" 1600 1000
render "m1-02-real-time-factor" 1600 1000
render "m1-03-speedup" 1600 1000
