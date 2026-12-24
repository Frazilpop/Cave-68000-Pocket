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
# pwrinst2, plegends, and their clones).
# The saving run asks for a clean point from <frame>, reads the state out and
# goes on N frames (default 300); the loaded run writes it in at its frame 30
# (--load-at) and runs the same N. Both write after.txt, one line a frame
# from the let-go: the picture's CRC, and the sound's over every clk_cpu
# clock; and sound.txt, the sound's CRC in windows of 557,056 clk_cpu (a
# frame) from the let-go. Every picture and every one of those windows must
# be the same. (after.txt cuts the sound where the pictures end, and a wake's
# raster restarts a clock off the saving run's: its sound column then differs
# wherever the sound isn't silent at the cut, though every clock is the same.)
# With --resave the loaded run also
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
# build/obj_z80 for Air Gallet and Sailor Moon, build/obj_pwr for Power
# Instinct 2 and Gogetsuji Legends) or the Pocket's (build/obj_pocket,
# build/obj_pocket_oki, build/obj_pocket_z80, build/obj_pocket_pwr). SAVE_EXTRA and
# LOAD_EXTRA add tb_ddonpach's own options to one run (split on spaces):
# SAVE_EXTRA="--ymz-log DIR/ymz.txt" shows what the sound was told around
# the freeze, "--all-frames --wav DIR/save.wav" the frames and samples to set
# beside a run that never saved.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo"
[ $# -ge 2 ] || { sed -n '3,30p' "$0"; exit 2; }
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
oki=0 z80=0 pwr=0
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
    pwrinst2*) game=7; pwr=1 ;;
    plegends*) game=8; pwr=1 ;;
    *) echo "state_test.sh: no game id for $set_name" >&2; exit 2 ;;
esac
if [ $pocket = 1 ]; then
    obj=build/obj_pocket; [ $oki = 1 ] && obj=build/obj_pocket_oki
    [ $z80 = 1 ] && obj=build/obj_pocket_z80
    [ $pwr = 1 ] && obj=build/obj_pocket_pwr
    tb=${OBJ:-$obj}/tb_pocket
else
    obj=build/obj_ddonpach; [ $oki = 1 ] && obj=build/obj_donpachi
    [ $z80 = 1 ] && obj=build/obj_z80
    [ $pwr = 1 ] && obj=build/obj_pwr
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
sa=$out/save/sound.txt; sb=$out/load/sound.txt
ns=$(wc -l < "$sa" | tr -d ' '); nsb=$(wc -l < "$sb" | tr -d ' ')
snd=$(paste -d'|' "$sa" "$sb" | awk -F'|' '$1 == $2 { n++; next } { exit } END { print n + 0 }')
sok=0; [ "$ns" -eq "$nsb" ] && [ "$snd" -eq "$ns" ] && [ "$ns" -ge "$after" ] && sok=1
# with a dirty frame every later picture must match
rest=$(paste -d'|' "$a" "$b" | awk -F'|' 'NR == 1 { next } { split($1, x, " "); split($2, y, " "); if (x[2] == y[2]) n++; else exit } END { print n + 1 }')
cut=""; [ "$same" -eq "$na" ] || cut=" (the frames' own cut of the sound is a clock or more apart)"
if [ "$na" -eq "$nb" ] && [ "$pic" -eq "$na" ] && [ "$na" -ge "$after" ] && [ $sok = 1 ]; then
    echo "after the let-go: $na frames, every picture and every clock of sound the same$cut"
elif [ $dirty = 1 ] && [ "$na" -eq "$nb" ] && [ "$rest" -eq "$na" ] && [ "$na" -ge "$after" ] && [ $sok = 1 ]; then
    echo "after the let-go: $na frames, every picture but the first (a dirty frame, allowed) and every clock of sound the same"
else
    echo "after the let-go: the picture the same for $pic frames of $na saved and $nb loaded, the sound for $snd windows of $ns and $nsb"; ok=0
    paste -d'|' "$a" "$b" | awk -F'|' -v s="$pic" 'NR > s && NR <= s + 3 { print "  picture: saved " $1 "  loaded " $2 }'
    paste -d'|' "$sa" "$sb" | awk -F'|' -v s="$snd" 'NR > s && NR <= s + 3 { print "  sound: saved " $1 "  loaded " $2 }'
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
