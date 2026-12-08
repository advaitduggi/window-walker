#!/bin/zsh
# Fills the Pokémon folder with a sprite pack for every Pokémon (right-facing walk, idle, work, cheer, sad, sleep and dance GIFs,
# which the buddy swaps between by mood), plus pokedex.json (number, types, species) that the panel's Pokédex view reads. The art is the community's PMD SpriteCollab walk animations (https://github.com/PMDCollab/SpriteCollab,
# free to copy and remix for non-commercial use), the data is PokeAPI's open csv files. Nothing from here goes into the app bundle:
# it only fills your own sprites folder. Your existing files are never overwritten.
#   Scripts/fetch-pokemon.sh [out dir]          (default ~/.window-walker/sprites/Pokémon)
#   WW_STAGE=1 Scripts/fetch-pokemon.sh <dir>   same, for a staging folder
set -u
cd "$(dirname "$0")/.."
OUT=${1:-$HOME/.window-walker/sprites/Pokémon}
CACHE=${WW_CACHE:-$HOME/.cache/window-walker-pokemon}
SC=https://raw.githubusercontent.com/PMDCollab/SpriteCollab/master
PK=https://raw.githubusercontent.com/PokeAPI/pokeapi/master/data/v2/csv
mkdir -p "$CACHE/sprite" "$OUT"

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
ONE
chmod +x $HELPER
export SC CACHE
seq 1 1025 | xargs -P 8 -n 1 $HELPER
rm -f $HELPER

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

echo "cutting GIFs…"
T=$(mktemp -d)
swiftc -O -o $T/pokemon-sprites Scripts/pokemon-sprites.swift || exit 1
$T/pokemon-sprites "$CACHE" "$OUT"
rm -rf $T
