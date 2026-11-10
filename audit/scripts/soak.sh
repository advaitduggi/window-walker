#!/bin/zsh
# soak.sh <pid> <minutes> <label> [interval_s=10] [outdir=audit/results]
# Samples CPU%, RSS and phys_footprint (bytes, via `footprint -j`) every <interval> seconds into a CSV, then prints
# the mean CPU, footprint slope (KB/min, least squares, first 20% skipped as warm-up) and a PASS/WARN/FAIL verdict
# (PASS: mean CPU < 1% and footprint drift < 5% over the post-warm-up window).
set -u
PID=${1:?pid}; MIN=${2:?minutes}; LABEL=${3:?label}; IV=${4:-10}; OUT=${5:-$(dirname $0)/../results}
mkdir -p $OUT; CSV=$OUT/soak-$LABEL.csv; TMPJ=$(mktemp -t wwsoak)
echo "t_s,cpu_pct,rss_kb,footprint_bytes" > $CSV
N=$(( MIN * 60 / IV )); T0=$(date +%s)
for i in $(seq 0 $N); do
  kill -0 $PID 2>/dev/null || { echo "pid $PID exited at sample $i" >&2; break; }
  read cpu rss <<< $(ps -o %cpu=,rss= -p $PID)
  footprint -j $TMPJ $PID >/dev/null 2>&1
  fp=$(python3 -I -c "import json;print(json.load(open('$TMPJ'))['processes'][0]['footprint'])" 2>/dev/null)
  echo "$(( $(date +%s) - T0 )),$cpu,$rss,${fp:-}" >> $CSV
  sleep $IV
done
rm -f $TMPJ
awk -F, -v label=$LABEL 'NR>1 && $4!="" {t[++n]=$1; c[n]=$2; f[n]=$4}
END { if(n<4){print "too few samples"; exit 1}
  s=int(n*0.2)+1; m=0; sx=sy=sxx=sxy=0; cs=0; cm=0
  for(i=1;i<=n;i++){cs+=c[i]; if(c[i]>cm)cm=c[i]}
  for(i=s;i<=n;i++){m++; sx+=t[i]; sy+=f[i]; sxx+=t[i]*t[i]; sxy+=t[i]*f[i]}
  slope=(m*sxy-sx*sy)/(m*sxx-sx*sx)          # bytes per second
  drift=(f[n]-f[s])/f[s]*100
  verdict=(cs/n<1 && drift<5)?"PASS":((cs/n<1 && drift<10)?"WARN":"FAIL")
  printf "%s: samples=%d meanCPU=%.2f%% maxCPU=%.1f%% footprint start=%.2fMB end=%.2fMB slope=%.1f KB/min drift(post-warmup)=%.2f%% => %s\n", label,n,cs/n,cm,f[s]/1048576,f[n]/1048576,slope*60/1024,drift,verdict }' $CSV
