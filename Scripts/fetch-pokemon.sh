#!/bin/zsh
# Fills the Pokémon folder with a sprite pack for every Pokémon (right-facing walk, idle, work, cheer, sad, sleep and dance GIFs,
# which the buddy swaps between by mood), plus pokedex.json (number, types, species) that the panel's Pokédex view reads. The art is the community's PMD SpriteCollab walk animations (https://github.com/PMDCollab/SpriteCollab,
# CC BY-NC 4.0: free to copy and remix for non-commercial use with credit, see the Credits section of the README), the data is PokeAPI's open csv files. Nothing from here goes into the app bundle:
# it only fills your own sprites folder. Your existing files are never overwritten.
#   Scripts/fetch-pokemon.sh [out dir]          (default ~/.window-walker/sprites/Pokémon)
#   WW_STAGE=1 Scripts/fetch-pokemon.sh <dir>   same, for a staging folder
# Shiny: the base form's shiny sheets (SpriteCollab sprite/<dex>/0000/0001/) are fetched into $CACHE/sprite/<dex>/shiny/ too and the generator mirrors every pack
# under <Pokémon>/<Name>/shiny/ (animations the shiny set lacks are the normal ones recoloured). It roughly doubles the cache: WW_SHINY=0 skips it.
#   Scripts/fetch-pokemon.sh --shiny-only [out dir]   adds just the shiny folders to an already installed library
#   Scripts/fetch-pokemon.sh --credits-only [out dir] adds just credits.json (the artists of each Pokémon) to an installed library
set -u
cd "$(dirname "$0")/.."
SHINY_ONLY=0
CREDITS_ONLY=0
ENCOUNTERS_ONLY=0
SHINY_PORTRAITS_ONLY=0
if [[ ${1:-} == --shiny-only ]]; then SHINY_ONLY=1; shift; fi
if [[ ${1:-} == --shiny-portraits-only ]]; then SHINY_PORTRAITS_ONLY=1; shift; fi   # only the shiny portraits, for an installed library that already has shiny folders
if [[ ${1:-} == --encounters-only ]]; then ENCOUNTERS_ONLY=1; shift; fi   # only encounters.json (stats, capture rates, moves for the wild encounters), for an installed library
if [[ ${1:-} == --credits-only ]]; then CREDITS_ONLY=1; shift; fi   # only who drew each Pokémon's sprites (credits.json), for an installed library
OUT=${1:-$HOME/.window-walker/sprites/Pokémon}
CACHE=${WW_CACHE:-$HOME/.cache/window-walker-pokemon}
SC=https://raw.githubusercontent.com/PMDCollab/SpriteCollab/master
PK=https://raw.githubusercontent.com/PokeAPI/pokeapi/master/data/v2/csv
mkdir -p "$CACHE/sprite" "$OUT"
# encounters.json: stats, capture rates and moves of every species (PokeAPI csv files, about 12 MB once).
write_encounters() {
  echo "encounter data (stats, capture rates, moves)…"
  for f in pokemon_species_names pokemon_types types pokemon_species pokemon_stats moves move_names move_flag_map pokemon_moves; do
    [[ -s $CACHE/$f.csv ]] || { curl -sSf -m 180 -o "$CACHE/$f.csv.part" "$PK/$f.csv" && mv "$CACHE/$f.csv.part" "$CACHE/$f.csv" } || { rm -f "$CACHE/$f.csv.part"; echo "could not fetch $f.csv (encounters skipped)"; return 1 }
  done
  local E=$(mktemp -d)
  swiftc -O -o $E/encounter-data Scripts/encounter-data.swift && $E/encounter-data "$CACHE" "$OUT"
  local r=$?; rm -rf $E; return $r
}
if (( ENCOUNTERS_ONLY )); then write_encounters; exit $?; fi
fetch_shiny_portraits() {
if [[ ${WW_SHINY:-1} != 0 ]]; then
echo "shiny portraits (shown instead of the normal ones while shiny is on)…"
mkdir -p "$CACHE/portrait"
SPH=$(mktemp)
cat > $SPH <<'ONE'
#!/bin/zsh
n=$(printf %04d $1)
[[ -e $CACHE/portrait/$n-shiny.none ]] && exit 0
f="$CACHE/portrait/$n-shiny.png"
[[ -s $f ]] || curl -sSf -m 30 -o $f "$SC/portrait/$n/0000/0001/Normal.png" 2>/dev/null || { rm -f $f; touch "$CACHE/portrait/$n-shiny.none"; exit 0 }
for e in Happy Joyous Sad Pain Angry Worried Surprised Determined Sigh Dizzy Stunned Crying; do
  f="$CACHE/portrait/$n-shiny-$e.png"
  [[ -s $f ]] || curl -sSf -m 30 -o $f "$SC/portrait/$n/0000/0001/$e.png" 2>/dev/null || rm -f $f
done
ONE
chmod +x $SPH
export SC CACHE
seq 1 1025 | xargs -P 8 -n 1 $SPH
rm -f $SPH
fi
}
if (( SHINY_PORTRAITS_ONLY )); then
  fetch_shiny_portraits
  T=$(mktemp -d); swiftc -O -o $T/pokemon-sprites Scripts/pokemon-sprites.swift || exit 1
  $T/pokemon-sprites --shiny-portraits-only "$CACHE" "$OUT"; rm -rf $T; exit 0
fi



echo "credits (SpriteCollab's tracker and artist names; the app shows them in the studio)…"
[[ -s $CACHE/tracker.json ]] || curl -sSf -m 120 -o "$CACHE/tracker.json" "$SC/tracker.json" || echo "could not fetch tracker.json (credits skipped)"
[[ -s $CACHE/credit_names.txt ]] || curl -sSf -m 60 -o "$CACHE/credit_names.txt" "$SC/credit_names.txt" || echo "could not fetch credit_names.txt (credits skipped)"
if (( CREDITS_ONLY )); then
  T=$(mktemp -d); swiftc -O -o $T/pokemon-sprites Scripts/pokemon-sprites.swift || exit 1
  $T/pokemon-sprites --credits-only "$CACHE" "$OUT"; rm -rf $T; exit 0
fi

echo "data tables…"
for f in pokemon_species_names pokemon_types types pokemon_species; do
  [[ -s $CACHE/$f.csv ]] || curl -sSf -m 60 -o "$CACHE/$f.csv" "$PK/$f.csv" || { echo "could not fetch $f.csv"; exit 1 }
done

echo "animation sheets (1-1025, 8 Pokémon at a time; already downloaded ones are skipped)…"
HELPER=$(mktemp)
cat > $HELPER <<'ONE'
#!/bin/zsh
n=$(printf %04d $1); d="$CACHE/sprite/$n"
mkdir -p $d
[[ -s $d/AnimData.xml ]] || curl -sSf -m 30 -o $d/AnimData.xml "$SC/sprite/$n/AnimData.xml" 2>/dev/null || { rm -rf $d; exit 0 }
# Only the animations a pack uses (a Pokémon without one simply has no such file: that mood keeps the walk art).
# every animation the Pokémon has (Attack, Strike, Shoot, Emit, Swing, Double, Rotate, Appeal, Eat, ...), plus the ones the moods use
list=(Walk Idle Charge Attack Hop Dance Twirl Hurt Pain Sleep ${(f)"$(grep -o '<Name>[A-Za-z0-9]*</Name>' $d/AnimData.xml | sed 's/<[^>]*>//g')"})
for a in ${(u)list}; do
  [[ -s $d/$a-Anim.png ]] || curl -sSf -m 30 -o $d/$a-Anim.png "$SC/sprite/$n/$a-Anim.png" 2>/dev/null || rm -f $d/$a-Anim.png
  # marker sheets: Shadow (white pixel = where the buddy stands) and Offsets (black pixel = body centre); only fetched when the Anim sheet exists
  if [[ -s $d/$a-Anim.png ]]; then
    for k in Shadow Offsets; do
      [[ -s $d/$a-$k.png ]] || curl -sSf -m 30 -o $d/$a-$k.png "$SC/sprite/$n/$a-$k.png" 2>/dev/null || rm -f $d/$a-$k.png
    done
  fi
done
# The shiny set (base form 0000/0001), same names and layout. A Pokémon without one is remembered (shiny.none) so it is not asked again.
# Shadow / Offsets sheets are taken only where they exist; the generator reuses the normal ones otherwise.
if [[ ${WW_SHINY:-1} != 0 && -s $d/Walk-Anim.png && ! -e $d/shiny.none ]]; then
  s=$d/shiny; mkdir -p $s
  [[ -s $s/AnimData.xml ]] || curl -sSf -m 30 -o $s/AnimData.xml "$SC/sprite/$n/0000/0001/AnimData.xml" 2>/dev/null || rm -f $s/AnimData.xml
  if [[ -s $s/AnimData.xml ]]; then
    for a in ${(u)list}; do
      [[ -s $d/$a-Anim.png ]] || continue
      [[ -s $s/$a-Anim.png ]] || curl -sSf -m 30 -o $s/$a-Anim.png "$SC/sprite/$n/0000/0001/$a-Anim.png" 2>/dev/null || rm -f $s/$a-Anim.png
      if [[ -s $s/$a-Anim.png ]]; then
        for k in Shadow Offsets; do
          [[ -s $s/$a-$k.png ]] || curl -sSf -m 30 -o $s/$a-$k.png "$SC/sprite/$n/0000/0001/$a-$k.png" 2>/dev/null || rm -f $s/$a-$k.png
        done
      fi
    done
  fi
  [[ -s $s/Walk-Anim.png ]] || { rm -rf $s; touch $d/shiny.none; }
fi
ONE
chmod +x $HELPER
export SC CACHE
seq 1 1025 | xargs -P 8 -n 1 $HELPER
rm -f $HELPER

fetch_shiny_portraits
if (( ! SHINY_ONLY )); then
echo "portraits (the picker shows these)…"
PH=$(mktemp)
cat > $PH <<'ONE'
#!/bin/zsh
n=$(printf %04d $1); f="$CACHE/portrait/$n.png"
[[ -s $f ]] || curl -sSf -m 30 -o $f "$SC/portrait/$n/Normal.png" 2>/dev/null || rm -f $f
ONE
chmod +x $PH
mkdir -p "$CACHE/portrait"
seq 1 1025 | xargs -P 8 -n 1 $PH
rm -f $PH

echo "emotion portraits (Happy, Joyous, Sad, Pain, Angry, Worried, Surprised, Determined, Sigh, Dizzy, Stunned, Crying)…"
EH=$(mktemp)
cat > $EH <<'ONE'
#!/bin/zsh
n=$(printf %04d $1)
for e in Happy Joyous Sad Pain Angry Worried Surprised Determined Sigh Dizzy Stunned Crying; do
  f="$CACHE/portrait/$n-$e.png"
  [[ -s $f ]] || curl -sSf -m 30 -o $f "$SC/portrait/$n/$e.png" 2>/dev/null || rm -f $f
done
ONE
chmod +x $EH
seq 1 1025 | xargs -P 8 -n 1 $EH
rm -f $EH
fi

echo "cutting GIFs…"
T=$(mktemp -d)
swiftc -O -o $T/pokemon-sprites Scripts/pokemon-sprites.swift || exit 1
if (( SHINY_ONLY )); then $T/pokemon-sprites --shiny-only "$CACHE" "$OUT"; else $T/pokemon-sprites "$CACHE" "$OUT"; fi
rm -rf $T
(( SHINY_ONLY )) || write_encounters
