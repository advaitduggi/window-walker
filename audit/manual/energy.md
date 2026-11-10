# Energy (manual: needs sudo and/or a GUI; nothing here was run by the audit)

## 1. powermetrics (sudo) - 60 s of per-process CPU/wakeups/energy for WindowWalker
```sh
# run in your own terminal; PID of the app:
PID=$(pgrep -x WindowWalker)
sudo powermetrics --samplers tasks,cpu_power --show-process-energy --show-process-gpu \
     -i 5000 -n 12 | tee audit/results/powermetrics.txt
grep -A3 -E "^WindowWalker|^Name .* ID" audit/results/powermetrics.txt | head -60
```
Read: `CPU ms/s` (want < 5 ms/s idle), `Intr wakeups/s` (want < 5/s; a hidden/off app ~0), `Energy Impact` column (want < 1).
Repeat three times: (a) pet walking, (b) Enabled off, (c) `pmset displaysleepnow` then wake.

## 2. Activity Monitor
Activity Monitor > Energy tab > column "Energy Impact" and "12 hr Power" (View > Columns). Find WindowWalker.
Also tick "Preventing Sleep" and confirm it says "No" (the app holds no power assertions; see 01-static P3).
`pmset -g assertions | grep -i WindowWalker` should print nothing.

## 3. Instruments / xctrace (GUI-free recording, 2 minutes)
```sh
xcrun xctrace record --template "Activity Monitor" --attach WindowWalker --time-limit 120s --output audit/results/activity.trace
xcrun xctrace record --template "Time Profiler"    --attach WindowWalker --time-limit 60s  --output audit/results/timeprofiler.trace
xcrun xctrace record --template "Core Animation"   --attach WindowWalker --time-limit 60s  --output audit/results/ca.trace   # "Color Blended Layers" etc.
open audit/results/activity.trace
```
(`--attach` may need the app to be debuggable; the shipped ad-hoc build is not hardened, so it usually works.
If it refuses, build with `-D SELFTEST`-free debug entitlement `com.apple.security.get-task-allow`.)
