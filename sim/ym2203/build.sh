#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build the YM2203 bench against MAME's ymfm (third_party/mame/3rdparty/ymfm).
# Run from the repository root.
#   sim/ym2203/build.sh         $OBJ/tb_ym2203: the board's chip, rtl/cave/YM2203.sv
# OBJ= another directory (default build/obj_ym2203).
set -euo pipefail
# a Quartus compile already running is waited for (tools/wait_quartus.sh)
tools/wait_quartus.sh
YMFM=$PWD/third_party/mame/3rdparty/ymfm/src
YMFM_SRC="$YMFM/ymfm_opn.cpp $YMFM/ymfm_misc.cpp $YMFM/ymfm_adpcm.cpp $YMFM/ymfm_ssg.cpp"
mkdir -p build/tmp
export TMPDIR="$PWD/build/tmp"
OBJ=${OBJ:-build/obj_ym2203}
verilator --cc --exe --build -j 0 -O3 --x-assign fast --x-initial 0 \
  -Wno-fatal -Wno-lint -Wno-style --public-flat-rw -GTSCALE=2 \
  --top-module YM2203 --Mdir "$OBJ" -o tb_ym2203 \
  -CFLAGS "-O2 -std=c++17 -I$YMFM" \
  rtl/cave/CaveVoiceRam.sv rtl/cave/CaveFmTables.sv rtl/cave/YM2203.sv sim/ym2203/tb_ym2203.cpp $YMFM_SRC
