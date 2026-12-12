#!/bin/zsh
# overhaul-diff.sh <baseline dir> <new dir>: per scenario, line counts and the diff with timestamps, ids and the cue= field removed.
a=${1:?baseline}; b=${2:?new}
norm() { sed -E 's/^[0-9:.]+ //; s/ cue=[0-9]+//; s/[0-9]{2,}\.[0-9]+/N/g' "$1" 2>/dev/null; }
for f in $a/*.log; do
  n=${f:t}; echo "== ${n%.log}: $(wc -l < $f | tr -d ' ') -> $(wc -l < $b/$n 2>/dev/null | tr -d ' ') lines"
  diff <(norm $f) <(norm $b/$n) | grep -E '^[<>]' | head -${DIFFMAX:-12}
done
