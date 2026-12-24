#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build the ROM loader's bench. Run from the repository root.
#   sim/loader/build.sh            build/obj_loader/tb_loader, the loader as the Z80 bitstream has it (UNPACK)
#   sim/loader/build.sh --plain    build/obj_loader_plain/, as the main and DonPachi's have it
#   sim/loader/build.sh --tiles    build/obj_loader_tiles/, as Power Instinct 2's has it (TILES)
#   build/obj_loader/tb_loader <file.rom> <SDRAM's file.rom> [more pairs]   (tb_loader.cpp)
# LOADER= another pocket_rom_loader.sv (one without the read port: OLD=1), OBJ= another build folder.
set -euo pipefail
# a Quartus compile already running is waited for (tools/wait_quartus.sh)
tools/wait_quartus.sh
unpack=1 tiles=0 obj=build/obj_loader
if [ "${1:-}" = "--plain" ]; then unpack=0 obj=build/obj_loader_plain; shift; fi
if [ "${1:-}" = "--tiles" ]; then unpack=0 tiles=1 obj=build/obj_loader_tiles; shift; fi
OBJ="${OBJ:-$obj}"
mkdir -p "$OBJ" build/tmp
export TMPDIR="$PWD/build/tmp"
defs=()
if [ "${OLD:-0}" = 1 ]; then defs=(+define+OLD_LOADER); fi
verilator --cc --exe --build -j 0 -O3 --x-assign fast --x-initial 0 \
  -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
  --top-module tb_loader --Mdir "$OBJ" -o tb_loader -CFLAGS "-O2 -DTILES=$tiles" -GUNPACK=$unpack -GTILES=$tiles ${defs[@]+"${defs[@]}"} \
  sim/loader/tb_loader.sv sim/ddonpach/dcfifo.sv third_party/pocket-utils/ip/data_loader.sv \
  "${LOADER:-pocket/src/fpga/core/pocket_rom_loader.sv}" \
  rtl/mem/cave_sdram.sv rtl/mem/kaneko_sdram.sv sim/models/sdram_model.sv \
  sim/loader/tb_loader.cpp "$@"
