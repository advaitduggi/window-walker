#!/bin/zsh
# run_all.sh -- the regression set, in the order to run it before a release. ~25 min with default soak lengths.
set -u; R=$(cd $(dirname $0)/../..; pwd); S=$R/audit/scripts; mkdir -p $R/audit/results
$S/build_probes.sh
for g in $HOME/.window-walker/sprites/*/*.gif; do $R/audit/build/decode "$g" 48 2; $R/audit/build/decode "$g" 160 2; done > $R/audit/results/decode_raw.txt
FX=$(mktemp -d); python3 -I $S/gen_fixtures.py $FX >/dev/null; for f in $FX/*.gif; do $R/audit/build/decode "$f" 48 2; done > $R/audit/results/fixtures_raw.txt; rm -rf $FX
for g in "Marvel/Spiderman" "Pokémon/Blastoise"; do $R/audit/build/pacing "$HOME/.window-walker/sprites/$g.gif" 8; done > $R/audit/results/pacing_raw.txt
$S/persist_test.sh > $R/audit/results/persist_raw.txt
$S/run_soak.sh ${1:-5} | tee $R/audit/results/soak-summary.txt
$S/distribution_checks.sh $R/audit/build/WindowWalker.app | tee $R/audit/results/distribution.txt
swiftc -O -target arm64-apple-macos13.0 -module-name ic $R/audit/scripts/iconcheck/main.swift $R/Sources/WindowWalker/Bubbles.swift $R/Sources/WindowWalker/BubbleIcons.swift $R/Sources/WindowWalker/ClaudeTools.swift -o $R/audit/build/iconcheck && $R/audit/build/iconcheck 2>&1 | tail -1
$R/Scripts/netcheck.sh
swiftc -O -target arm64-apple-macos13.0 -module-name netguard $R/audit/scripts/netguard/main.swift $R/Sources/WindowWalker/SpotifyNet.swift -o $R/audit/build/netguard && $R/audit/build/netguard | tail -1
