#!/bin/zsh
# overhaul-asserts.sh <dir>: log assertions over a scenario run (debug logs only). Prints PASS / FAIL per assertion.
d=${1:?dir}
ok() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fi }
secs() { awk -F'[: ]' '{print $1*3600+$2*60+$3}'; }
ok "each cue id appears once per scenario" "! for f in $d/*.log; do grep -o 'cue id=[0-9]*' \$f | sort | uniq -d; done | grep -q ."
ok "the '!' shows within 0.6 s of panelOpened (no bubble up)" "t0=\$(grep 'kind=panelOpened' $d/panel_nobubble.log | head -1 | cut -d' ' -f1 | secs); t1=\$(grep 'bubbles badge' $d/panel_nobubble.log | head -1 | cut -d' ' -f1 | secs); [[ -n \$t0 && -n \$t1 ]] && (( t1 - t0 < 0.6 ))"
ok "the '!' shows within 0.6 s of panelOpened (bubble up)" "t0=\$(grep 'kind=panelOpened' $d/panel_bubble.log | head -1 | cut -d' ' -f1 | secs); t1=\$(grep 'bubbles music:bubble#' $d/panel_bubble.log | head -1 | cut -d' ' -f1 | secs); [[ -n \$t0 && -n \$t1 ]] && (( t1 - t0 < 0.6 ))"
ok "every song change hops (idle)" "[[ \$(grep -c 'hop key=hop#' $d/song_skip5_idle.log) == \$(grep -c 'song id=' $d/song_skip5_idle.log) ]]"
ok "every song change hops (Claude working)" "[[ \$(grep -c 'hop key=hop#' $d/song_skip5_claude.log) == \$(grep -c 'song id=' $d/song_skip5_claude.log) ]]"
ok "no bubble layer without a live overlay cue (no ORPHAN)" "! grep -q ORPHAN $d/*.log"
ok "hop animation keys are named hop#<cue id>" "! grep -Eq 'hop key=(songHop|hop)( |$)' $d/*.log"
ok "saved size equals decoded and live size (no SIZE line)" "! grep -q ' SIZE ' $d/*.log"
ok "the song cover pops under the same cue as its hop" "c=\$(grep 'kind=song ' $d/song_change.log | head -1 | sed -E 's/.*cue id=([0-9]+).*/\1/; s/.* id=([0-9]+) .*/\1/'); [[ -n \$c ]] && grep -q \"overlay start cue=\$c kind=songCover\" $d/song_change.log"
ok "a body end never comes before its start (per cue)" "! for f in $d/*.log; do awk '/body start cue=/{s[\$4]=1} /body end cue=/{ if(!(\$4 in s)) print FILENAME\": \"\$0 }' \$f; done | grep -q ."
