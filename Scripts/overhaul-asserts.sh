#!/bin/zsh
# overhaul-asserts.sh <dir>: log assertions over a scenario run (debug logs only). Prints PASS / FAIL per assertion.
d=${1:?dir}
ok() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fi }
secs() { awk -F'[: ]' '{print $1*3600+$2*60+$3}'; }
ok "each cue id appears once per scenario" "! for f in $d/*.log; do grep -o 'cue id=[0-9]*' \$f | sort | uniq -d; done | grep -q ."
ok "the '!' shows within 0.6 s of panelOpened (no bubble up)" "t0=\$(grep 'kind=panelOpened' $d/panel_nobubble.log | head -1 | cut -d' ' -f1 | secs); t1=\$(grep 'bubbles badge' $d/panel_nobubble.log | head -1 | cut -d' ' -f1 | secs); [[ -n \$t0 && -n \$t1 ]] && (( t1 - t0 < 0.6 ))"
ok "the '!' shows within 0.6 s of panelOpened (bubble up)" "t0=\$(grep 'kind=panelOpened' $d/panel_bubble.log | head -1 | cut -d' ' -f1 | secs); t1=\$(grep 'bubbles music:quick' $d/panel_bubble.log | head -1 | cut -d' ' -f1 | secs); [[ -n \$t0 && -n \$t1 ]] && (( t1 - t0 < 0.6 ))"
ok "every song change hops (idle)" "[[ \$(grep -c 'hop key=songHop' $d/song_skip5_idle.log) == \$(grep -c 'song id=' $d/song_skip5_idle.log) ]]"
ok "every song change hops (Claude working)" "[[ \$(grep -c 'hop key=songHop' $d/song_skip5_claude.log) == \$(grep -c 'song id=' $d/song_skip5_claude.log) ]]"
