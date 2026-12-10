#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# A save state in the board harness: the run that saved against a fresh run
# that loaded its file, from the clock each lets go.
#
#   tools/pocket/state_test.sh <set> <frame> [--press LIST] [--after N]
#                              [--resave] [--pocket] [--load-at F]
#                              [--out DIR]
#
# <set> is a ROM image's name in build/pocket (ddonpach, esprade, uopoko,
# guwange, feversos, dfeveron, gaia, theroes, donpachi, agallet, sailormn,
# and their clones).
# The saving run asks for a clean point from <frame>, reads the state out and
# goes on N frames (default 300); the loaded run writes it in at its frame 30
# (--load-at) and runs the same N. Both write after.txt, one line a frame
# from the let-go: the picture's CRC, and the sound's over every clk_cpu
# clock. They must be the same, every line. With --resave the loaded run also
# reads the state back before it lets go, and that file must be the saved one
# bar the frame number (bytes 0x1C-0x1F). When the saving run froze in a
# frame whose bank on screen had been written after its draw began (the engine
# takes one after 30 tries; Air Gallet in play), the loaded run redraws that
# bank as it now is, so its first picture may differ, and only that one.
# --press is tb_ddonpach's (MAME's
# field names, frames of the saving run); the loaded run follows it from the
# let-go. --pocket runs both on the Pocket's memories (sim/ddonpach/build.sh
# --pocket's harness). Needs sim/ddonpach/build.sh's harnesses: the board's
# (OBJ, default build/obj_ddonpach, build/obj_donpachi for DonPachi,
# build/obj_z80 for Air Gallet and Sailor Moon) or the Pocket's
# (build/obj_pocket, build/obj_pocket_oki, build/obj_pocket_z80). SAVE_EXTRA and
# LOAD_EXTRA add tb_ddonpach's own options to one run (split on spaces):
# SAVE_EXTRA="--ymz-log DIR/ymz.txt" shows what the sound was told around
# the freeze, "--all-frames --wav DIR/save.wav" the frames and samples to set
# beside a run that never saved.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo"
[ $# -ge 2 ] || { sed -n '3,29p' "$0"; exit 2; }
set_name=$1; frame=$2; shift 2
press=""; after=300; resave=0; out=""; pocket=0; load_at=30
while [ $# -gt 0 ]; do
    case $1 in
        --press) press=$2; shift 2 ;;
        --after) after=$2; shift 2 ;;
        --resave) resave=1; shift ;;
        --pocket) pocket=1; shift ;;
        --load-at) load_at=$2; shift 2 ;;
        --out) out=$2; shift 2 ;;
        *) echo "state_test.sh: unknown $1" >&2; exit 2 ;;
    esac
done
oki=0 z80=0
case $set_name in
    feversos|dfeveron) game=0 ;;
    ddonpach|ddonpachj) game=1 ;;
    donpachi|donpachij|donpachijs|donpachikr|donpachihk) game=2; oki=1 ;;
    esprade|espradej|espradejo) game=3 ;;
    uopoko|uopokoj) game=4 ;;
    guwange|guwanges) game=5 ;;
    gaia|theroes|theroesa) game=6 ;;
    agallet*) game=9; z80=1 ;;
    sailormn|sailormn*) game=10; z80=1 ;;
    *) echo "state_test.sh: no game id for $set_name" >&2; exit 2 ;;
esac
if [ $pocket = 1 ]; then
    obj=build/obj_pocket; [ $oki = 1 ] && obj=build/obj_pocket_oki
    [ $z80 = 1 ] && obj=build/obj_pocket_z80
    tb=${OBJ:-$obj}/tb_pocket
else
    obj=build/obj_ddonpach; [ $oki = 1 ] && obj=build/obj_donpachi
    [ $z80 = 1 ] && obj=build/obj_z80
    tb=${OBJ:-$obj}/tb_ddonpach
fi
rom=build/pocket/$set_name.rom
[ -x "$tb" ] && [ -f "$rom" ] || { echo "state_test.sh: need $tb and $rom" >&2; exit 1; }
out=${out:-build/state/$set_name-$frame$([ $pocket = 1 ] && echo -pocket || true)}
rm -rf "$out"; mkdir -p "$out"
pa=(); [ -n "$press" ] && pa=(--press "$press")

"$tb" "$rom" $game $((frame + after + 200)) "$out/save" --state-save "$frame" "$out/state.sta" \
    --after "$after" ${pa[@]+"${pa[@]}"} ${SAVE_EXTRA:-} 2>&1 | grep -v '^frame ' > "$out/save.log" || true
[ -f "$out/state.sta" ] || { cat "$out/save.log" | tail -5; echo "no state saved"; echo FAIL; exit 1; }
re=(); [ $resave = 1 ] && re=(--resave "$out/resave.sta")
"$tb" "$rom" $game 100000 "$out/load" --state-load "$out/state.sta" --load-at "$load_at" \
    --after "$after" ${re[@]+"${re[@]}"} ${pa[@]+"${pa[@]}"} ${LOAD_EXTRA:-} 2>&1 | grep -v '^frame ' > "$out/load.log" || true

grep '^state:' "$out/save.log" | sed 's/^/saved:  /'
grep '^state:' "$out/load.log" | sed 's/^/loaded: /'
a=$out/save/after.txt; b=$out/load/after.txt
[ -f "$a" ] && [ -f "$b" ] || { echo "no after.txt from one of the runs"; echo FAIL; exit 1; }
na=$(wc -l < "$a" | tr -d ' '); nb=$(wc -l < "$b" | tr -d ' ')
same=$(paste -d'|' "$a" "$b" | awk -F'|' '$1 == $2 { n++; next } { exit } END { print n + 0 }')
pic=$(paste -d'|' "$a" "$b" | awk -F'|' '{ split($1, x, " "); split($2, y, " "); if (x[2] == y[2]) n++; else exit } END { print n + 0 }')
ok=1
dirty=0; grep -q 'first picture may differ' "$out/save.log" && dirty=1
# with a dirty frame: frame 0's sound and every later line must match
rest=$(paste -d'|' "$a" "$b" | awk -F'|' 'NR == 1 { split($1, x, " "); split($2, y, " "); if (x[3] != y[3]) { print 0; exit } next }
                                           $1 == $2 { n++; next } { exit } END { print n + 1 }')
if [ "$na" -eq "$nb" ] && [ "$same" -eq "$na" ] && [ "$na" -ge "$after" ]; then
    echo "after the let-go: $na frames, every picture and every clock of sound the same"
elif [ $dirty = 1 ] && [ "$na" -eq "$nb" ] && [ "$rest" -eq "$na" ] && [ "$na" -ge "$after" ]; then
    echo "after the let-go: $na frames, every picture but the first (a dirty frame, allowed) and every clock of sound the same"
else
    echo "after the let-go: the same for $same frames (the picture for $pic) of $na saved and $nb loaded"; ok=0
    paste -d'|' "$a" "$b" | awk -F'|' -v s="$same" 'NR > s && NR <= s + 3 { print "  saved " $1 "  loaded " $2 }'
fi
if [ $resave = 1 ]; then
    if [ -f "$out/resave.sta" ] &&
       cmp -s <(head -c 28 "$out/state.sta") <(head -c 28 "$out/resave.sta") &&
       cmp -s <(tail -c +33 "$out/state.sta") <(tail -c +33 "$out/resave.sta"); then
        echo "read straight back: the same file, bar the frame number"
    else
        echo "read straight back: DIFFERS"; ok=0
        [ -f "$out/resave.sta" ] && cmp -l "$out/state.sta" "$out/resave.sta" | head -8 | sed 's/^/  /'
    fi
fi
[ $ok = 1 ] && echo PASS || { echo FAIL; exit 1; }
