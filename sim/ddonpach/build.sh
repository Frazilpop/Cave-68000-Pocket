#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build the whole-board harness. Run from the repository root.
#   sim/ddonpach/build.sh [extra verilator args]
#   sim/ddonpach/build.sh --pocket [extra verilator args]
#   sim/ddonpach/build.sh [--pocket] --oki [extra verilator args]
#   sim/ddonpach/build.sh [--pocket] --z80 [extra verilator args]
#   sim/ddonpach/build.sh [--pocket] --pwr [extra verilator args]
# The binary is build/obj_ddonpach/tb_ddonpach: the board with behavioural
# memories in upstream's protocols. --oki builds the board as the DonPachi
# bitstream has it (CAVE_OKI: SoundOki in place of the YMZ280B), into
# build/obj_donpachi/tb_ddonpach (with --pocket build/obj_pocket_oki/).
# --z80 builds it as the Air Gallet and Sailor Moon bitstream has it
# (CAVE_Z80: game ids 9 and 10, the Z80 sound board in place of the
# YMZ280B), into build/obj_z80/ (with --pocket build/obj_pocket_z80/).
# --pwr builds it as the Power Instinct 2 and Gogetsuji Legends bitstream has
# it (CAVE_PWR beside CAVE_Z80: game ids 7 and 8), into build/obj_pwr/ (with
# --pocket build/obj_pocket_pwr/).
# --anz (last, with none of the others) builds the reference with the shell's
# pocket_analogizer and RndMnkIII's module (pocket/src/fpga/analogizer/) on
# the board's raster, into build/obj_anz/: tb_ddonpach's --anz-* options.
# --video (after --pocket and --z80 or --pwr) puts the shell's pocket_video on the
# board's raster, with release 1.2.0's beside it as the reference (git show,
# the module renamed), into build/obj_pocket_video/ (build/obj_pocket_z80_video/):
# tb_pocket then checks the Pocket's video bus, clock by clock (--underscan).
# With --pocket it is build/obj_pocket/
# tb_pocket: the board behind its Pocket adapters (rtl/top/cave68000_mem.sv)
# on the shell's own memory servants and models of the parts
# (sim/ddonpach/cave68000_psim.sv). fx68k reads its microcode from
# microrom.mem and nanorom.mem in the working directory (the bootstrap links
# them at the root), so run either from the root too.
# fx68k is hdl/, the very text Quartus builds (board.qip) with its save-state
# patch (tools/patches/fx68k-state.patch): Verilator wants the nanocode
# struct packed, so a copy with that one change goes into build/fx68k/, and
# --noassert because the ALU's `unique case` is not full in every state.
# pocket_state.sv, the Pocket's side of the save states, is built as a model
# of its own (Vbridge, in <obj>/bridge/) for tb_ddonpach's --bridge: its two
# clocks are driven apart from the board's.
set -euo pipefail
# a Quartus compile already running is waited for (tools/wait_quartus.sh)
tools/wait_quartus.sh
pocket=0 oki=0 z80=0 pwr=0
if [ "${1:-}" = "--pocket" ]; then pocket=1; shift; fi
if [ "${1:-}" = "--oki" ]; then oki=1; shift; fi
if [ "${1:-}" = "--z80" ]; then z80=1; shift; fi
if [ "${1:-}" = "--pwr" ]; then z80=1; pwr=1; shift; fi
video=0
if [ "${1:-}" = "--video" ]; then video=1; shift; fi
anz=0
if [ "${1:-}" = "--anz" ]; then anz=1; shift; fi
mkdir -p build/tmp build/fx68k
export TMPDIR="$PWD/build/tmp"
F=third_party/fx68k/hdl
sed 's/^typedef struct {/typedef struct packed {/' "$F/fx68k.sv" > build/fx68k/fx68k.sv
tv80=rtl/tv80
common=(--cc --exe --build -j 0 -O3 --x-assign fast --x-initial 0 --noassert
  -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-TIMESCALEMOD
  rtl/cave/savestate/*.sv rtl/cave/*.sv rtl/top/cave68000.sv rtl/top/cave68000_state.sv
  sim/models/arcadia_models.sv build/fx68k/fx68k.sv $F/fx68kAlu.sv $F/uaddrPla.sv
  $tv80/tv80_core.v $tv80/tv80_alu.v $tv80/tv80_mcode.v $tv80/tv80_reg.v)
if [ "$oki" = 1 ]; then common+=(+define+CAVE_OKI -CFLAGS -DCAVE_OKI); fi
if [ "$z80" = 1 ]; then common+=(+define+CAVE_Z80 -CFLAGS -DCAVE_Z80); fi
if [ "$pwr" = 1 ]; then common+=(+define+CAVE_PWR -CFLAGS -DCAVE_PWR); fi
if [ "$anz" = 1 ]; then
  # scandoubler.v's colour-depth branch for a remainder it never has here
  # selects zero bits, which Quartus passes over and Verilator refuses: the
  # harness compiles a copy with the width held at one
  sed 's/ -:n\]/ -:(n>0?n:1)]/g' pocket/src/fpga/analogizer/scandoubler.v > build/tmp/scandoubler_sim.v
  # serlatch_gc.v reads a seventeenth bit from NES and SNES pads into bit 16
  # of a 16-bit register: a write that does nothing (IEEE 1800 11.5.1, and
  # Quartus), which Verilator wraps onto bit 0, the pads' first button
  sed 's/^\( *\)\(p[12]b_r\[((counter>>1)-1)\] <= i_dat[12];\)/\1if (((counter>>1)-1) < 6'"'"'d16) \2/' \
    pocket/src/fpga/analogizer/serlatch_gc.v > build/tmp/serlatch_gc_sim.v
  common+=(+define+ANALOGIZER -CFLAGS -DANALOGIZER
    pocket/src/fpga/core/pocket_sync.sv pocket/src/fpga/core/pocket_analogizer.sv
    $(ls pocket/src/fpga/analogizer/*.v pocket/src/fpga/analogizer/*.sv | grep -v -e scandoubler.v -e serlatch_gc.v)
    build/tmp/scandoubler_sim.v build/tmp/serlatch_gc_sim.v)
fi
if [ "$video" = 1 ]; then
  git show v1.2.0:pocket/src/fpga/core/pocket_video.sv |
    sed 's/^module pocket_video /module pocket_video_ref /' > build/tmp/pocket_video_ref.sv
  common+=(+define+APF_VIDEO -CFLAGS -DAPF_VIDEO
    pocket/src/fpga/core/pocket_video.sv build/tmp/pocket_video_ref.sv)
fi
bridge_model() {
  local size=(); [ "$pwr" = 1 ] && size=(-GSIZE=393216)      # its file is 0x60000 bytes
  verilator --cc --build -j 0 -O2 --x-assign fast --x-initial 0 ${size[@]+"${size[@]}"} \
    -Wno-fatal -Wno-lint -Wno-style --prefix Vbridge --top-module pocket_state -Mdir "$1/bridge" \
    -CFLAGS -O2 pocket/src/fpga/core/pocket_state.sv third_party/pocket-utils/ip/data_loader.sv \
    sim/ddonpach/dcfifo.sv pocket/src/fpga/apf/common.v > "$1/bridge.log" 2>&1 ||
    { grep -E '%Error' "$1/bridge.log" | head -20; exit 1; }
}
if [ "$pocket" = 1 ]; then
  obj=${OBJ:-build/obj_pocket}
  [ "$oki" = 1 ] && obj=${OBJ:-build/obj_pocket_oki}
  [ "$z80" = 1 ] && obj=${OBJ:-build/obj_pocket_z80}
  [ "$pwr" = 1 ] && obj=${OBJ:-build/obj_pocket_pwr}
  [ "$video" = 1 ] && obj=${OBJ:-${obj}_video}
  mkdir -p "$obj"
  bridge_model "$obj"
  verilator "${common[@]}" \
    --top-module cave68000_psim --Mdir "$obj" -o tb_pocket \
    -CFLAGS "-O2 -DPOCKET_MEM -I$PWD/$obj/bridge" -LDFLAGS "$PWD/$obj/bridge/Vbridge__ALL.a" "$@" \
    rtl/mem/*.sv rtl/top/cave68000_mem.sv \
    pocket/src/fpga/core/pocket_psram_rows.sv pocket/src/fpga/core/pocket_sram.sv \
    pocket/src/fpga/core/pocket_inputs.sv pocket/src/fpga/core/pocket_volume.sv \
    sim/models/sdram_model.sv sim/models/psram_model.sv sim/models/sram_model.sv \
    sim/ddonpach/cave68000_psim.sv sim/ddonpach/tb_ddonpach.cpp
else
  obj=${OBJ:-build/obj_ddonpach}
  [ "$anz" = 1 ] && obj=${OBJ:-build/obj_anz}
  [ "$oki" = 1 ] && obj=${OBJ:-build/obj_donpachi}
  [ "$z80" = 1 ] && obj=${OBJ:-build/obj_z80}
  [ "$pwr" = 1 ] && obj=${OBJ:-build/obj_pwr}
  mkdir -p "$obj"
  bridge_model "$obj"
  verilator "${common[@]}" \
    --top-module cave68000_sim --Mdir "$obj" -o tb_ddonpach \
    -CFLAGS "-O2 -I$PWD/$obj/bridge" -LDFLAGS "$PWD/$obj/bridge/Vbridge__ALL.a" "$@" \
    sim/ddonpach/cave68000_sim.sv sim/ddonpach/tb_ddonpach.cpp
fi
