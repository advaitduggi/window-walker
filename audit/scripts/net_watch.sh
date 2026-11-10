#!/bin/zsh
# net_watch.sh <pid> <seconds> -- lists the process's internet sockets every 0.3 s and prints each distinct one seen.
PID=$1; END=$(( $(date +%s) + $2 )); typeset -A seen
while (( $(date +%s) < END )); do
  lsof -nP -i -a -p $PID 2>/dev/null | tail -n +2 | while read l; do [[ -z ${seen[$l]:-} ]] && { seen[$l]=1; echo "$(date +%T) $l"; }; done
  sleep 0.3
done
echo "net_watch done (distinct socket lines: ${#seen})"
