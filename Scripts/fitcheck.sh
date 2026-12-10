#!/bin/zsh
# Fit audit: runs the look solver (the same path the app uses) over every downloaded sprite pack, with no UI, and reports outliers.
# Pure read and compute: it never writes preferences, so it is safe next to the real app. Build is `swiftc -D FITCHECK` (a headless path in main.swift).
#   Scripts/fitcheck.sh                       audit ~/.window-walker/sprites
#   Scripts/fitcheck.sh --only Lapras         buddies whose name contains this
#   Scripts/fitcheck.sh --limit 50 --json out.json
#   Scripts/fitcheck.sh --compare old.json    only buddies whose size, offset or flags changed (run before and after a solver change)
#   Options: --root <dir> --overlap 0.10 --margin 1.5 --bar <pt>
# Exit: 0 nothing flagged, 1 something flagged, 2 packs could not be read.
set -u
cd "$(dirname "$0")/.."
BIN=${TMPDIR:-/tmp}/windowwalker-fitcheck
swiftc -D FITCHECK -O -wmo -target arm64-apple-macos13.0 -module-name WindowWalker -o $BIN Sources/WindowWalker/*.swift 2>&1 | grep -E "error|warning" && exit 2
$BIN "$@"
