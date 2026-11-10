#!/bin/zsh
# watch_state.sh [pid] -- prints time, CPU%, RSS and footprint every 2 s (for the sleep/wake checklist).
PID=${1:-$(pgrep -x WindowWalker | head -1)}
while kill -0 $PID 2>/dev/null; do
  read cpu rss <<< $(ps -o %cpu=,rss= -p $PID); echo "$(date +%T) pid=$PID cpu=$cpu% rss=${rss}KB"; sleep 2
done
