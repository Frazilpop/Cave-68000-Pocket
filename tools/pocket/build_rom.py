#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Kaneko 16-bit arcade core, Analogue Pocket port — Copyright (C) 2026 alphanu1
# Adapted for Cave 68000: this board's sets, regions and byte orders.
"""Build the Pocket's SDRAM image (<set>.rom) for the Cave 68000 board from MAME zips.

    python3 -I tools/pocket/build_rom.py ddonpach ~/Downloads build/pocket
    python3 -I tools/pocket/build_rom.py all      ~/Downloads build/pocket
    python3 -I tools/pocket/build_rom.py guwange  ~/Downloads build/roms --regions

THE CONTRACT is the layout each game's image follows (LAYOUT_ORDER and the
offsets OFFSETS asserts): the regions packed one after another in the order
the MiSTer core's MRAs concatenate them – program, EEPROM, samples, layer 0,
layer 1, layer 2, sprites – so every region starts where upstream's
CaveGameConfig expects it and the board's tables are untouched. DonPachi is
the exception: its second OKI's samples are MAME's whole 3 MB region and the
NMK112's fold of it (below), where upstream's MRA has 1 MB, so its layers and
sprites start later and CaveGameConfig's entry for it says where. Air Gallet
and Sailor Moon (game ids 9 and 10, the Z80 board) had no MRA upstream: their
images follow the same order with the sound CPU's program after the EEPROM
(below), and CaveGameConfig's entries for them are this file's. So are those
for Power Instinct 2 and Gogetsuji Legends (7 and 8), which share one layout.
One file per set, no gaps, the size the regions add up to. The Pocket loads the file at
bridge address 0 and the shell writes byte n to SDRAM byte n (Air Gallet's
and Sailor Moon's graphics and Power Instinct 2's sprites apart, below).

Byte order within a region is the MRA's, which is how the board reads it:
  program   MAME's region order – even byte = the 68000 word's high byte
            (ROM_LOAD16_BYTE: the first file on even bytes, the second on odd;
            DonPachi's one file is ROM_LOAD16_WORD_SWAP, its bytes swapped in
            pairs)
  EEPROM    the zip's 128-byte file as it is (MAME: ROM_LOAD16_WORD)
  samples, layers   the files as they are, one after another
  DonPachi's samples   oki0 the first OKI's 2 MB; oki1 the second's 3 MB as
            MAME has them, then its last 1 MB again: the NMK112 picks one of
            64 pages of 64 KB, and MAME maps pages 48-63 of a 48-page region
            onto 32-47 (map_non_power_of_two), so the image holds all 64 and
            the board reads page * 64 KB straight through
  Air Gallet and Sailor Moon
            program   MAME's whole 4 MB maincpu region: the word-swapped
                      512 KB program at 0, Sailor Moon's 2 MB data ROM at
                      0x200000 (also word-swapped), zeros between, so a 68000
                      address is its image offset
            z80       the sound CPU's 512 KB ROM as it is
            oki0/1    the two OKIs' 2 MB regions as MAME has them (Sailor
                      Moon's second, 512 KB, there four times: ROM_RELOAD)
            layer2    6-bit tiles: MAME keeps four bits a pixel in one ROM,
                      the first half of the region, and two in another,
                      unpacked at start-up into the second half
                      (sailormn_unpack_tiles). The image holds the two ROMs
                      as they are, side by side: each 16-bit word {d, p}, p
                      the four-bit ROM's byte, d the two-bit ROM's, the same
                      d in both words of a pair (file_6bpp()). The shell's
                      loader makes the tiles of it as it writes SDRAM: the
                      8bpp layout the layer processor already decodes, a
                      pixel v as {v[5:4], 00, v[3:0]} (board_6bpp())
            sprites   the files as they are; Sailor Moon's still encrypted:
                      the loader moves each word where MAME's
                      sailormn_decrypt_cb would (decrypt_sailormn_sprites())
            marker    the word at 0x080000, in the program region's zeros, is
                      1 (Air Gallet) or 2 (Sailor Moon): the loader unpacks
                      only a file that has it and writes it as zero. Files
                      made before 1.2.2 hold the graphics as SDRAM does, with
                      a zero there, and still load as they are. to_sdram()
                      is what the loader makes of either kind
  Power Instinct 2 and Gogetsuji Legends
            program   the 2 MB program, then the 1 MB data ROM at 600000
                      (zeros on Power Instinct 2, as MAME's region is)
            EEPROM    128 bytes of FF: the sets have none, and the board's
                      93C46 starts erased
            z80       the sound CPU's first 128 KB, all its bank register
                      reaches (Gogetsuji Legends' US ROM is 256 KB)
            oki0/1    the two OKIs' 4 MB regions as they are
            layers    the files as they are; Power Instinct 2's 1 MB ones are
                      there twice, so a tile number past the ROM's end finds
                      the tile MAME does (it takes it modulo the ROM)
            sprites   the files as they are, scrambled: the loader moves each
                      word where MAME's pwrinst2_decrypt_cb would
                      (decrypt_pwrinst2_sprites())
  sprites   the files as they are – ddonpach's are NOT word-swapped the way
            MAME's ROM_LOAD16_WORD_SWAP leaves its region; esprade's and
            guwange's pairs are byte-interleaved (file A on even bytes, file
            B on odd), not MAME's 32-bit word swap; guwange's second pair is
            there twice, as MAME's ROM_RELOAD and the MRA both have it.
verify_rom.py knows these permutations and checks every region against
MAME's own copy.

FILES ARE FOUND BY CRC32, NOT BY NAME OR PATH. A merged zip keeps a clone's
program ROMs under <clone>/; a split set keeps them in <clone>.zip. Every
zip in ZIPDIR is indexed (central directory only, nothing decompressed until
needed), the set's own zip and its parent's are preferred – a zip named
"ddonpach(1).zip", a browser's second download, counts as ddonpach.zip – and
a directory ZIPDIR/<set>/ of loose files is accepted too. Size and CRC must
both match; zipfile re-checks the CRC as it decompresses.

No patches but MAME's own: upstream's MRAs patch DoDonPachi's program past
its ROM check and the EEPROMs to enable the third button; MAME boots the sets
as dumped, and so does this core. MAME puts one word right in pwrinst2a (one
of Kurara's moves, init_pwrinst2a), so its image has that word too.

--regions writes OUTDIR/<set>_<region>.bin for every region, in the image's
byte order, for the Verilator harness.

This reads ROMs named on the command line and writes only where told –
build/ by convention, which is gitignored. No ROM data is baked in here.
"""

import argparse
import hashlib
import os
import re
import sys
import zipfile
import zlib

# --------------------------------------------------------------------- layout
# The regions in the image's order. A set without one (gaia and theroes have
# no EEPROM; uopoko has one layer, feversos two) simply skips it.
LAYOUT_ORDER = ["prog", "eeprom", "z80", "ymz", "oki0", "oki1", "layer0", "layer1", "layer2", "layer3", "sprites"]

# Where upstream's CaveGameConfig expects each region, by game id: checked
# against the packing when an image is built, so a wrong size cannot pass.
OFFSETS = {
    1: {"ymz": 0x0100080, "layer0": 0x0500080, "layer1": 0x0700080, "layer2": 0x0900080, "sprites": 0x0b00080},  # ddonpach
    3: {"ymz": 0x0100080, "layer0": 0x0500080, "layer1": 0x0d00080, "layer2": 0x1500080, "sprites": 0x1900080},  # esprade
    5: {"ymz": 0x0100080, "layer0": 0x0500080, "layer1": 0x0d00080, "layer2": 0x1100080, "sprites": 0x1500080},  # guwange
    0: {"ymz": 0x0100080, "layer0": 0x0500080, "layer1": 0x0700080, "sprites": 0x0900080},                       # feversos
    4: {"ymz": 0x0100080, "layer0": 0x0300080, "sprites": 0x0700080},                                            # uopoko
    6: {"ymz": 0x0100000, "layer0": 0x0d00000, "layer1": 0x1100000, "layer2": 0x1500000, "sprites": 0x1900000},  # gaia
    2: {"eeprom": 0x0080000, "oki0": 0x0080080, "oki1": 0x0280080,                                               # donpachi
        "layer0": 0x0680080, "layer1": 0x0780080, "layer2": 0x0880080, "sprites": 0x08c0080},
    7: {"eeprom": 0x0300000, "z80": 0x0300080, "oki0": 0x0320080, "oki1": 0x0720080,                          # pwrinst2
        "layer0": 0x0b20080, "layer1": 0x0d20080, "layer2": 0x0f20080, "layer3": 0x1120080, "sprites": 0x11a0080},
    9: {"eeprom": 0x0400000, "z80": 0x0400080, "oki0": 0x0480080, "oki1": 0x0680080,                          # agallet
        "layer0": 0x0880080, "layer1": 0x0980080, "layer2": 0x0b80080, "sprites": 0x0f80080},
    10: {"eeprom": 0x0400000, "z80": 0x0400080, "oki0": 0x0480080, "oki1": 0x0680080,                         # sailormn
         "layer0": 0x0880080, "layer1": 0x0a80080, "layer2": 0x0c80080, "sprites": 0x2080080},
}
OFFSETS[8] = OFFSETS[7]                                                                                       # plegends

# ------------------------------------------------------------------ ROM_START
# Transcribed from cave.cpp's ROM_START blocks for the nineteen sets (CRCs
# and sizes), laid out as the MRAs concatenate them:
#
#   ("L", name, crc, offset, length)          the file as it is
#   ("B", name, crc, offset, length)          ROM_LOAD16_BYTE: file byte k -> offset + 2k
#   ("W", name, crc, offset, length)          ROM_LOAD16_WORD_SWAP: the file's bytes swapped in pairs
#   ("P", name, crc, offset, length, src, n)  n bytes of the file from src, as they are
#   ("I", (nameA, crcA), (nameB, crcB), offset, length_each)
#                                             byte-interleaved pair: A[k] -> offset + 2k, B[k] -> offset + 2k + 1
#   ("C", offset, bytes)                      constant bytes, no file's
#
# Region: (size, ops).


def L(n, c, o, s): return ("L", n, c, o, s)
def B(n, c, o, s): return ("B", n, c, o, s)
def I(a, b, o, s): return ("I", a, b, o, s)
def W(n, c, o, s): return ("W", n, c, o, s)
def P(n, c, o, s, src, k): return ("P", n, c, o, s, src, k)
def C(o, data): return ("C", o, data)


def _prog(even, odd):
    return (0x100000, [B(even[0], even[1], 0x000000, 0x080000), B(odd[0], odd[1], 0x000001, 0x080000)])


def _eeprom(name, crc):
    return (0x80, [L(name, crc, 0, 0x80)])


# DoDonPachi: three layers (4bpp, 4bpp, 8bpp), 4bpp sprites without zoom.
def _ddonpach(prog, eeprom):
    return {
        "prog": _prog(*prog),
        "eeprom": _eeprom(*eeprom),
        "ymz": (0x400000, [L("u6.bin", 0x9dfdafaf, 0x000000, 0x200000),
                           L("u7.bin", 0x795b17d5, 0x200000, 0x200000)]),
        "layer0": (0x200000, [L("u60.bin", 0x903096a7, 0, 0x200000)]),
        "layer1": (0x200000, [L("u61.bin", 0xd89b7631, 0, 0x200000)]),
        "layer2": (0x200000, [L("u62.bin", 0x292bfb6b, 0, 0x200000)]),
        "sprites": (0x800000, [L("u50.bin", 0x14b260ec, 0x000000, 0x200000),
                               L("u51.bin", 0xe7ba8cce, 0x200000, 0x200000),
                               L("u52.bin", 0x02492ee0, 0x400000, 0x200000),
                               L("u53.bin", 0xcb4c10f0, 0x600000, 0x200000)]),
    }


# ESP Ra.De.: three 8bpp layers, 8bpp zoomed sprites in two byte-interleaved pairs.
def _esprade(prog):
    return {
        "prog": _prog(*prog),
        "eeprom": _eeprom("eeprom-esprade.bin", 0x315fb546),
        "ymz": (0x400000, [L("esp_u19.u19", 0xf54b1cab, 0, 0x400000)]),
        "layer0": (0x800000, [L("esp_u54.u54", 0xe7ca6936, 0x000000, 0x400000),
                              L("esp_u55.u55", 0xf53bd94f, 0x400000, 0x400000)]),
        "layer1": (0x800000, [L("esp_u52.u52", 0xe7abe7b4, 0x000000, 0x400000),
                              L("esp_u53.u53", 0x51a0f391, 0x400000, 0x400000)]),
        "layer2": (0x400000, [L("esp_u51.u51", 0x0b9b875c, 0, 0x400000)]),
        "sprites": (0x1000000, [I(("esp_u63.u63", 0x2f2fe92c), ("esp_u64.u64", 0x491a3da4), 0x000000, 0x400000),
                                I(("esp_u65.u65", 0x06563efe), ("esp_u66.u66", 0x7bbe4cfc), 0x800000, 0x400000)]),
    }


# Guwange: as ESP Ra.De.; the second sprite pair is loaded twice (ROM_RELOAD).
def _guwange(prog):
    return {
        "prog": _prog(*prog),
        "eeprom": _eeprom("eeprom-guwange.bin", 0xc3174959),
        "ymz": (0x400000, [L("u0462.bin", 0xb3d75691, 0, 0x400000)]),
        "layer0": (0x800000, [L("u101.bin", 0x0369491f, 0, 0x800000)]),
        "layer1": (0x400000, [L("u10102.bin", 0xe28d6855, 0, 0x400000)]),
        "layer2": (0x400000, [L("u10103.bin", 0x0fe91b8e, 0, 0x400000)]),
        "sprites": (0x2000000, [I(("u083.bin", 0xadc4b9c4), ("u082.bin", 0x3d75876c), 0x0000000, 0x800000),
                                I(("u086.bin", 0x188e4f81), ("u085.bin", 0xa7d5659e), 0x1000000, 0x400000),
                                I(("u086.bin", 0x188e4f81), ("u085.bin", 0xa7d5659e), 0x1800000, 0x400000)]),
    }


# Fever SOS / Dangun Feveron: two 4bpp layers, 4bpp zoomed sprites.
def _feversos(prog, eeprom):
    return {
        "prog": _prog(*prog),
        "eeprom": _eeprom(*eeprom),
        "ymz": (0x400000, [L("cv01-u19.bin", 0x5f5514da, 0, 0x400000)]),
        "layer0": (0x200000, [L("cv01-u50.bin", 0x7a344417, 0, 0x200000)]),
        "layer1": (0x200000, [L("cv01-u49.bin", 0xd21cdda7, 0, 0x200000)]),
        "sprites": (0x800000, [L("cv01-u25.bin", 0xa6f6a95d, 0x000000, 0x400000),
                               L("cv01-u26.bin", 0x32edb62a, 0x400000, 0x400000)]),
    }


# Puzzle Uo Poko: one 8bpp layer, 4bpp zoomed sprites.
def _uopoko(prog):
    return {
        "prog": _prog(*prog),
        "eeprom": _eeprom("eeprom-uopoko.bin", 0xf4a24b95),
        "ymz": (0x200000, [L("cave_cv-02_u4.u4", 0xa2d0d755, 0, 0x200000)]),
        "layer0": (0x400000, [L("cave_cv-02_u49.u49", 0x12fb11bb, 0, 0x400000)]),
        "sprites": (0x400000, [L("cave_cv-02_u33.u33", 0x5d142ad2, 0, 0x400000)]),
    }


# Gaia Crusaders and Thunder Heroes: three 8bpp layers, 4bpp zoomed sprites,
# 12 MB of samples, DIP switches and no EEPROM.
def _gaia(prog, snd3, bg, obj):
    return {
        "prog": _prog(*prog),
        "ymz": (0xc00000, [L(snd3[0][0], snd3[0][1], 0x000000, 0x400000),
                           L(snd3[1][0], snd3[1][1], 0x400000, 0x400000),
                           L(snd3[2][0], snd3[2][1], 0x800000, 0x400000)]),
        "layer0": (0x400000, [L(bg[0][0], bg[0][1], 0, 0x400000)]),
        "layer1": (0x400000, [L(bg[1][0], bg[1][1], 0, 0x400000)]),
        "layer2": (0x400000, [L(bg[2][0], bg[2][1], 0, 0x400000)]),
        "sprites": (0x800000, [L(obj[0][0], obj[0][1], 0x000000, 0x400000),
                               L(obj[1][0], obj[1][1], 0x400000, 0x400000)]),
    }


# DonPachi: two OKI M6295s behind the NMK112 instead of the YMZ280B, two 4bpp
# layers and an 8x8 4bpp text layer, 4bpp sprites without zoom; one
# word-swapped program ROM. The sets differ in the program and the text ROM
# (and in what MAME calls the same EEPROM file).
def _donpachi(prog, text, eeprom="eeprom-donpachi.bin"):
    return {
        "prog": (0x080000, [W(prog[0], prog[1], 0, 0x080000)]),
        "eeprom": _eeprom(eeprom, 0x315fb546),
        "oki0": (0x200000, [L("atdp.u33", 0xd749de00, 0, 0x200000)]),
        "oki1": (0x400000, [L("atdp.u32", 0x0d89fcca, 0x000000, 0x100000),
                            L("atdp.u33", 0xd749de00, 0x100000, 0x200000),
                            P("atdp.u33", 0xd749de00, 0x300000, 0x200000, 0x100000, 0x100000)]),
        "layer0": (0x100000, [L("atdp.u54", 0x6bda6b66, 0, 0x100000)]),
        "layer1": (0x100000, [L("atdp.u57", 0x0a0e72b9, 0, 0x100000)]),
        "layer2": (0x040000, [L(text[0], text[1], 0, 0x040000)]),
        "sprites": (0x400000, [L("atdp.u44", 0x7189e953, 0x000000, 0x200000),
                               L("atdp.u45", 0x6984173f, 0x200000, 0x200000)]),
        # not in the image (LAYOUT_ORDER has no "pal"): MAME will not start
        # the set without it, so verify_rom.py stages it with the rest
        "pal": (0x155, [L("peel18cv8p-15.u18", 0x3f4787e9, 0, 0x155)]),
    }


# Air Gallet: the Z80 board – a Z80 with a YM2151 and two OKI M6295s – two
# 4bpp layers and a 6-bit one, 4bpp zoomed sprites. Every region of the
# twelve sets is the same but the program (two versions) and the factory
# EEPROM (six regions). The first layer's and the 6-bit layer's two-bit
# ROMs are loaded with ROM_CONTINUE over themselves: only their second
# megabyte is in MAME's region.
def _agallet(prog, eeprom):
    return {
        "prog": (0x400000, [W(prog[0], prog[1], 0, 0x080000)]),
        "eeprom": _eeprom(*eeprom),
        "z80": (0x080000, [L("bp962a.u9", 0x06caddbe, 0, 0x080000)]),
        "oki0": (0x200000, [L("bp962a.u48", 0xae00a1ce, 0, 0x200000)]),
        "oki1": (0x200000, [L("bp962a.u47", 0x6d4e9737, 0, 0x200000)]),
        "layer0": (0x100000, [P("bp962a.u53", 0xfcd9a107, 0, 0x200000, 0x100000, 0x100000)]),
        "layer1": (0x200000, [L("bp962a.u54", 0x0cfa3409, 0, 0x200000)]),
        "layer2": (0x400000, [L("bp962a.u57", 0x6d608957, 0x000000, 0x200000),
                              P("bp962a.u65", 0x135fcf9a, 0x200000, 0x200000, 0x100000, 0x100000)]),
        "sprites": (0x400000, [L("bp962a.u76", 0x858da439, 0x000000, 0x200000),
                               L("bp962a.u77", 0xea2ba35e, 0x200000, 0x200000)]),
    }


# Sailor Moon: Air Gallet's board with a 2 MB data ROM beside the program, a
# 20 MB 6-bit layer whose lower 2 MB of tiles the game banks, and encrypted
# sprites. Three program versions, six EEPROMs.
def _sailormn(prog, eeprom):
    return {
        "prog": (0x400000, [W(prog[0], prog[1], 0x000000, 0x080000),
                            W("bpsm.u46", 0x32084e80, 0x200000, 0x200000)]),
        "eeprom": _eeprom(*eeprom),
        "z80": (0x080000, [L("bpsm945a.u9", 0x438de548, 0, 0x080000)]),
        "oki0": (0x200000, [L("bpsm.u48", 0x498e4ed1, 0, 0x200000)]),
        "oki1": (0x200000, [L("bpsm.u47", 0x0f2901b9, 0x000000, 0x080000),
                            L("bpsm.u47", 0x0f2901b9, 0x080000, 0x080000),
                            L("bpsm.u47", 0x0f2901b9, 0x100000, 0x080000),
                            L("bpsm.u47", 0x0f2901b9, 0x180000, 0x080000)]),
        "layer0": (0x200000, [L("bpsm.u53", 0xb9b15f83, 0, 0x200000)]),
        "layer1": (0x200000, [L("bpsm.u54", 0x8f00679d, 0, 0x200000)]),
        "layer2": (0x1400000, [L("bpsm.u57", 0x86be7b63, 0x000000, 0x200000),
                               L("bpsm.u58", 0xe0bba83b, 0x200000, 0x200000),
                               L("bpsm.u62", 0xa1e3bfac, 0x400000, 0x200000),
                               L("bpsm.u61", 0x6a014b52, 0x600000, 0x200000),
                               L("bpsm.u60", 0x992468c0, 0x800000, 0x200000),
                               L("bpsm.u65", 0xf60fb7b5, 0xa00000, 0x200000),
                               L("bpsm.u64", 0x6559d31c, 0xc00000, 0x200000),
                               P("bpsm.u63", 0xd57a56b4, 0xe00000, 0x200000, 0x100000, 0x100000)]),
        "sprites": (0x400000, [L("bpsm.u76", 0xa243a5ba, 0x000000, 0x200000),
                               L("bpsm.u77", 0x5179a4ac, 0x200000, 0x200000)]),
    }


# Power Instinct 2 and Gogetsuji Legends: the Z80 board with a YM2203 in place
# of the YM2151 and the two OKIs behind an NMK112, four 4bpp layers (the last
# an 8x8 text layer) and scrambled 4bpp sprites without zoom. Both games' ROMs
# go into one layout. The pals are MAME's alone, as DonPachi's is.
def _pwrinst2(prog, z80, text, plegends=False, patch=()):
    def pair(k, off):
        return [B(prog[k][0], prog[k][1], off, 0x080000), B(prog[k + 1][0], prog[k + 1][1], off + 1, 0x080000)]

    def twice(n, c):
        return [L(n, c, 0, 0x100000), L(n, c, 0x100000, 0x100000)]
    sprites = [L(n, c, k * 0x200000, 0x200000) for k, (n, c) in enumerate((
        ("g02.u61", 0x91e30398), ("g02.u62", 0xd9455dd7), ("g02.u63", 0x4d20560b),
        ("g02.u64", 0xb17b9b6e), ("g02.u65", 0x08541878), ("g02.u66", 0xbecf2a36),
        *((("atgs.u1", 0xaa6f34a9), ("atgs.u2", 0x553eda27)) if plegends else (("g02.u67", 0x52fe2b8b),))))]
    return {
        "prog": (0x300000, pair(0, 0) + pair(2, 0x100000)
                 + ([B("d15.u4", 0x6352cec0, 0x200000, 0x080000), B("d17.u5", 0x7af810d8, 0x200001, 0x080000)]
                    if plegends else []) + [C(o, d) for o, d in patch]),
        "eeprom": (0x80, [C(0, b"\xff" * 0x80)]),
        "z80": (0x020000, [P(z80[0], z80[1], 0, z80[2], 0, 0x020000) if z80[2] > 0x020000 else L(*z80[:2], 0, 0x020000)]),
        "oki0": (0x400000, [L("g02.u53", 0xc4bdd9e0, 0x000000, 0x200000),
                            L("g02.u54", 0x1357d50e, 0x200000, 0x200000)]),
        "oki1": (0x400000, [L("g02.u55", 0x2d102898, 0x000000, 0x200000),
                            L("g02.u56", 0x9ff50dda, 0x200000, 0x200000)]),
        "layer0": (0x200000, [L("atgs.u78", 0x16710ecb, 0, 0x200000) if plegends else L("g02.u78", 0x1eca63d2, 0, 0x200000)]),
        "layer1": (0x200000, [L("atgs.u81", 0xcb2aca91, 0, 0x200000)] if plegends else twice("g02.u81", 0x8a3ff685)),
        "layer2": (0x200000, [L("atgs.u89", 0x65f45a0f, 0, 0x200000)] if plegends else twice("g02.u89", 0x373e1f73)),
        "layer3": (0x080000, [L(text[0], text[1], 0, 0x080000)]),
        "sprites": (0x200000 * len(sprites), sprites),
        "pal": (0x3ff, [L("peel18cv8p-15.u7", 0xe02b2d2b, 0x000, 0x155),
                        L("peel18cv8p-15.u21", 0x7ca78400, 0x155, 0x155),
                        L("peel18cv8p-15.u25", 0x61b414df, 0x2aa, 0x155)]),
    }


# What MAME does to a region at start-up (init_agallet, init_sailormn), by
# game id: the 6-bit layer's two-bit half unpacked, Sailor Moon's sprites
# decrypted. The image leaves these to the shell's loader; to_sdram() applies
# them, then BOARD_FORM, to say what it writes to SDRAM.
def unpack_6bpp(rgn):
    """sailormn_unpack_tiles: the two-bit pairs in the region's third quarter
    spread over its second half, one pair in the low two bits of a nibble."""
    n = len(rgn)
    half, quarter = n // 2, n // 4
    src = bytes(rgn[half:half + quarter])
    lo = bytes(((d & 0x03) << 4) | ((d & 0x0c) >> 2) for d in range(256))
    hi = bytes((d & 0x30) | ((d & 0xc0) >> 6) for d in range(256))
    out = bytearray(rgn)
    out[half::2] = src.translate(lo)
    out[half + 1::2] = src.translate(hi)
    return out


SAILORMN_SPRITE_BITS = (15, 10, 12, 6, 11, 1, 13, 3, 16, 17, 2, 5, 14, 7, 18, 8, 4, 19, 9, 0)


def decrypt_sailormn_sprites(src):
    """sailormn_decrypt_cb: out[i ^ 0x950c4] = src[bitswap(i)], the bitswap
    moving address bits 19..0 (bits 23..20 stay)."""
    def table(shift):
        t = []
        for v in range(1024):
            a = 0
            for k, b in enumerate(SAILORMN_SPRITE_BITS):     # result bit 19 - k <- bit b
                if ((v << shift) >> b) & 1:
                    a |= 1 << (19 - k)
            t.append(a)
        return t
    t_lo, t_hi = table(0), table(10)
    n = len(src)
    out = bytearray(n)
    for i in range(n):
        out[i ^ 0x950c4] = src[(i & ~0xfffff) | t_hi[(i >> 10) & 0x3ff] | t_lo[i & 0x3ff]]
    return out


def decrypt_pwrinst2_sprites(src):
    """pwrinst2_decrypt_cb: within each 128-byte tile the words change places
    (word address bits 5..0 of the result from the source's 1, 3, 5, 0, 2, 4)
    and each word's bytes swap. MAME's bitswap, its exchange of bits 2 and 1
    when they are equal and its ^ 7 come to just that. The board reads these
    sprites as it does ddonpach's, a word's bytes in the other order
    (to_sdram()), so what is left for the loader is the words' places."""
    n = len(src)
    out = bytearray(n)
    for w in range(64):
        i = 2 * w
        j = ((i >> 2) & 1) << 6 | ((i >> 4) & 1) << 5 | ((i >> 6) & 1) << 4 \
            | ((i >> 1) & 1) << 3 | ((i >> 3) & 1) << 2 | ((i >> 5) & 1) << 1
        out[j + 1::128] = src[i::128]
        out[j::128] = src[i + 1::128]
    return out


MAME_INIT = {
    7: {"sprites": decrypt_pwrinst2_sprites},
    8: {"sprites": decrypt_pwrinst2_sprites},
    9: {"layer2": unpack_6bpp},
    10: {"layer2": unpack_6bpp, "sprites": decrypt_sailormn_sprites},
}


def board_6bpp(rgn):
    """MAME's (unpacked) 6-bit layer region as the board's 8bpp-layout tiles.
    MAME's layout_8x8x6_2 takes a pixel's low four bits from the first half
    (packed, MSB first: pixel 0 the high nibble) and its top two from the low
    two bits of the same nibble in the second half. layout_8x8x8, which the
    board decodes, puts a pixel's bits 3:0 and 7:4 in the same nibble of a
    byte pair, 64 bytes a tile. With the pixel written {v[5:4], 00, v[3:0]},
    each pair is MAME's first-half byte and its second-half byte with each
    nibble's low pair moved up two bits."""
    half = len(rgn) // 2
    up = bytes(((d & 0x33) << 2) & 0xff for d in range(256))
    out = bytearray(len(rgn))
    out[0::2] = rgn[:half]
    out[1::2] = bytes(rgn[half:]).translate(up)
    return out


BOARD_FORM = {9: {"layer2": board_6bpp}, 10: {"layer2": board_6bpp}}


def file_6bpp(rgn):
    """The 6-bit layer's two ROMs, as loaded (the first half the four-bit
    ROM, the third quarter the two-bit one), as the image holds them: word w
    is {the two-bit ROM's byte w // 2, the four-bit ROM's byte w}."""
    n = len(rgn)
    half, quarter = n // 2, n // 4
    out = bytearray(n)
    out[0::2] = rgn[:half]
    out[1::4] = rgn[half:half + quarter]
    out[3::4] = rgn[half:half + quarter]
    return out


# The regions the image holds in a form of its own, which the loader turns
# into BOARD_FORM's (MAME_INIT's regions are left as loaded), and the marker
# word that says so, by game id.
FILE_FORM = {9: {"layer2": file_6bpp}, 10: {"layer2": file_6bpp}}
MARK_AT = 0x080000
MARK = {9: 1, 10: 2}


def to_sdram(setname, img):
    """What the shell's loader writes to SDRAM from a set's image: the image
    itself, but for Air Gallet's and Sailor Moon's files with the marker,
    whose graphics are put as MAME leaves them at start-up, in the board's
    form, and the marker as zero, and Power Instinct 2's and Gogetsuji
    Legends' sprites, which are MAME's with each word's bytes swapped."""
    game = SETS[setname]["game"]
    if game in (7, 8):
        out = bytearray(img)
        for rname, off, size in layout(setname):
            if rname in MAME_INIT[game]:
                rgn = MAME_INIT[game][rname](img[off:off + size])
                rgn[0::2], rgn[1::2] = rgn[1::2], rgn[0::2]
                out[off:off + size] = rgn
        return bytes(out)
    if game not in MARK or img[MARK_AT:MARK_AT + 2] != MARK[game].to_bytes(2, "little"):
        return img
    out = bytearray(img)
    for rname, off, size in layout(setname):
        rgn = img[off:off + size]
        if rname == "layer2":
            half, quarter = size // 2, size // 4
            raw = bytearray(size)
            raw[:half] = rgn[0::2]
            raw[half:half + quarter] = rgn[1::4]
            rgn = board_6bpp(unpack_6bpp(raw))
        elif rname in MAME_INIT.get(game, {}):
            rgn = MAME_INIT[game][rname](rgn)
        out[off:off + size] = rgn
    out[MARK_AT:MARK_AT + 2] = b"\0\0"
    return bytes(out)


def _set(parent, game, regions):
    return {"parent": parent, "game": game, "regions": regions}


GAIA_SND = [("snd1.447", 0x92770a52), ("snd2.454", 0x329ae1cf), ("snd3.455", 0x4048d64e)]
GAIA_BG = [("bg1.989", 0x013a693d), ("bg2.995", 0x783cc62f), ("bg3.998", 0xbcd61d1c)]
GAIA_OBJ = [("obj1.736", 0xf4f84e5d), ("obj2.738", 0x15c2a9ce)]
THEROES_SND = [("crvsaders-snd1.u0447", 0x92770a52), ("crvsaders-snd2.u0454", 0x329ae1cf), ("t-hero-snd3.u0455", 0x52b0b2c0)]
THEROES_BG = [("t-hero-bg1.u0999", 0x47b0fb40), ("t-hero-bg2.u0995", 0xb16237a1), ("t-hero-bg3.u0998", 0x08eb5604)]
THEROES_OBJ = [("t-hero-obj1.u0736", 0x35090f7c), ("t-hero-obj2.u0738", 0x71605108)]

SETS = {
    # DoDonPachi (World, 1997 2/ 5 Master Ver.) and Japan
    "ddonpach":  _set(None, 1, _ddonpach((("b1.u27", 0xb5cdc8d3), ("b2.u26", 0x6bbb063a)), ("eeprom-ddonpach.bin", 0x315fb546))),
    "ddonpachj": _set("ddonpach", 1, _ddonpach((("u27.bin", 0x2432ff9b), ("u26.bin", 0x4f3a914a)), ("eeprom-ddonpach.bin", 0x315fb546))),
    # ESP Ra.De. (World 4/22 International), Japan 4/21 and 4/14 Master
    "esprade":   _set(None, 3, _esprade((("u42.int", 0x3b510a73), ("u41.int", 0x97c1b649)))),
    "espradej":  _set("esprade", 3, _esprade((("u42_ver.2", 0x75d03c42), ("u41_ver.2", 0x734b3ef0)))),
    "espradejo": _set("esprade", 3, _esprade((("u42.bin", 0x0718c7e5), ("u41.bin", 0xdef30539)))),
    # Guwange (Japan 1999 6/24 Master) and the 2000 7/7 Special Ver.
    "guwange":   _set(None, 5, _guwange((("gu-u0127.bin", 0xf86b5293), ("gu-u0129.bin", 0x6c0e3b93)))),
    "guwanges":  _set("guwange", 5, _guwange((("gu-u0127b.bin", 0x64667d2e), ("gu-u0129b.bin", 0xa99c6b6c)))),
    # Fever SOS (World 98/09/25) – MAME's parent – and Dangun Feveron (Japan 98/09/17)
    "feversos":  _set(None, 0, _feversos((("cv01-u34.sos", 0x24ef3ce6), ("cv01-u33.sos", 0x64ff73fd)), ("eeprom-feversos.bin", 0xd80303aa))),
    "dfeveron":  _set("feversos", 0, _feversos((("cv01-u34.bin", 0xbe87f19d), ("cv01-u33.bin", 0xe53a7db3)), ("eeprom-dfeveron.bin", 0xc3174959))),
    # Puzzle Uo Poko (World) and Japan
    "uopoko":    _set(None, 4, _uopoko((("u26.u26", 0xb445c9ac), ("u25.u25", 0xa1258482)))),
    "uopokoj":   _set("uopoko", 4, _uopoko((("u26j.u26", 0xe7eec050), ("u25j.u25", 0x68cb6211)))),
    # Gaia Crusaders; Thunder Heroes sets 1 and 2
    "gaia":      _set(None, 6, _gaia((("prg1.127", 0x47b904b2), ("prg2.128", 0x469b7794)), GAIA_SND, GAIA_BG, GAIA_OBJ)),
    "theroes":   _set(None, 6, _gaia((("t-hero-epm1.u0127", 0x09db7195), ("t-hero-epm0.u0129", 0x2d4e3310)), THEROES_SND, THEROES_BG, THEROES_OBJ)),
    "theroesa":  _set("theroes", 6, _gaia((("u0127", 0xa2c599a7), ("u0129", 0xf205a715)), THEROES_SND, THEROES_BG, THEROES_OBJ)),
    # DonPachi (US) – MAME's parent – Japan, Japan Satsuei version, Korea, Hong Kong
    "donpachi":   _set(None, 2, _donpachi(("prgu.u29", 0x89c36802), ("text.u58", 0x5dba06e7), "eeprom-donpachi.u10")),
    "donpachij":  _set("donpachi", 2, _donpachi(("prg.u29", 0x6be14af6), ("u58.bin", 0x285379ff))),
    "donpachijs": _set("donpachi", 2, _donpachi(("prg.u29", 0x810dbd42), ("u58.bin", 0x285379ff), "eeprom-donpachi.u10")),
    "donpachikr": _set("donpachi", 2, _donpachi(("prgk.u26", 0xbbaf4c8b), ("text.u58", 0x5dba06e7))),
    "donpachihk": _set("donpachi", 2, _donpachi(("37.u29", 0x71f39f30), ("u58.bin", 0x285379ff))),
}

# Power Instinct 2 (US) – MAME's parent –, its other US program (with the word
# MAME puts right at 00d46c), the two Gouketsuji Ichizoku 2 (Japan); Gogetsuji
# Legends (US) – MAME's parent – and Gouketsuji Gaiden (Japan).
SETS.update({
    "pwrinst2":   _set(None, 7, _pwrinst2((("g02.u45a", 0xddfff811), ("g02.u44a", 0x5561f620),
                                           ("g02.u43a", 0xc4fd5d62), ("g02.u42a", 0x56279c1c)),
                                          ("g02.u3a", 0xebea5e1e, 0x20000), ("g02.82a", 0x4b3567d6))),
    "pwrinst2a":  _set("pwrinst2", 7, _pwrinst2((("g02.u45", 0x7b33bc43), ("g02.u44", 0x8f6f6637),
                                                 ("g02.u43", 0x178e3d24), ("g02.u42", 0xa0b4ee99)),
                                                ("g02.u3a", 0xebea5e1e, 0x20000), ("g02.82a", 0x4b3567d6),
                                                patch=((0xd46c, b"\xd4\x82"),))),
    "pwrinst2j":  _set("pwrinst2", 7, _pwrinst2((("g02j.u45", 0x42d0abd7), ("g02j.u44", 0x362b7af3),
                                                 ("g02j.u43", 0xc94c596b), ("g02j.u42", 0x4f4c8270)),
                                                ("g02j.u3a", 0xeead01f1, 0x20000), ("g02j.82a", 0x3be86fe1))),
    "pwrinst2ja": _set("pwrinst2", 7, _pwrinst2((("g02_u45-j.u45", 0x0dc8a37b), ("g02_u44-j.u44", 0x42b35ec5),
                                                 ("g02_u43-j.u43", 0xc94c596b), ("g02_u42-j.u42", 0x4f4c8270)),
                                                ("g02_u3-j.u3", 0xeead01f1, 0x20000), ("g02_u82-j.u82", 0x3be86fe1))),
    "plegends":   _set(None, 8, _pwrinst2((("d12.u45", 0xed8a2e3d), ("d13.u44", 0x25821731),
                                           ("d14.u2", 0xc2cb1402), ("d16.u3", 0x50a1c63e)),
                                          ("d19.u3", 0x47598459, 0x40000), ("text.u82", 0xf57333ea), plegends=True)),
    "plegendsj":  _set("plegends", 8, _pwrinst2((("prog.u45", 0x94f53db2), ("prog.u44", 0xdb0ad756),
                                                 ("pr12.u2", 0x0e202559), ("pr12.u3", 0x54742f21)),
                                                ("sound.u3", 0x36f71520, 0x20000), ("text.u82", 0xf57333ea), plegends=True)),
})

# Air Gallet (Europe) – MAME's parent – and the other regions, then the older
# program's six; Sailor Moon 95/03/22B (Japan) – MAME's parent – and its
# regions, then 95/03/22 and 95/03/21. Within a version the sets differ only
# in the factory EEPROM.
AGALLET_NV = [("", "europe", 0xec38bf65), ("u", "usa", 0x72e65056), ("j", "japan", 0x0753f547),
              ("k", "korea", 0x7f41c253), ("t", "taiwan", 0x0af46742), ("h", "hongkong", 0x998d1a74)]
SAILORMN_NV = [("j", "japan", 0xea03c30a), ("e", "europe", 0x59a7dc50), ("u", "usa", 0x3915abe3),
               ("k", "korea", 0x0e7de398), ("t", "taiwan", 0x6c7e8c2a), ("h", "hongkong", 0x4d24c874)]
for _v, _prog_rom in (("", ("bp962a.u45", 0x24815046)), ("a", ("u45", 0x2cab18b0))):
    for _r, _region, _crc in AGALLET_NV:
        SETS[f"agallet{_v}{_r}"] = _set(None if not (_v or _r) else "agallet", 9,
                                        _agallet(_prog_rom, (f"agallet_{_region}.nv", _crc)))
for _v, _prog_rom in (("", ("bpsm945a.u45", 0x898c9515)), ("n", ("smprg.u45", 0x234f1152)),
                      ("o", ("smprg.u45", 0x97837ab4))):
    for _r, _region, _crc in SAILORMN_NV:
        _name = "sailormn" if (_v, _r) == ("", "j") else f"sailormn{_v}{_r}" if _v else f"sailormn{_r}"
        SETS[_name] = _set(None if _name == "sailormn" else "sailormn", 10,
                           _sailormn(_prog_rom, (f"sailormn_{_region}.nv", _crc)))


# --------------------------------------------------------------- ROM finding
def zip_stem(name):
    """ddonpach(1).zip and ddonpach (1).zip are ddonpach.zip downloaded again."""
    return re.sub(r"\s*\(\d+\)$", "", os.path.splitext(name)[0]).lower()


class RomIndex:
    """Every ROM file under ZIPDIR, keyed by (size, crc32).

    Zips: the central directory gives both without decompressing anything.
    Loose files: only under ZIPDIR/<set>/ for the sets asked about (and their
    parents), hashed on demand — a whole Downloads folder is not read.
    """

    def __init__(self, zipdir):
        self.zipdir = zipdir
        self.entries = {}        # (size, crc) -> [(stem, kind, path, member)]
        self._loose_done = set()
        for name in sorted(os.listdir(zipdir)):
            path = os.path.join(zipdir, name)
            if name.lower().endswith(".zip") and os.path.isfile(path):
                try:
                    zf = zipfile.ZipFile(path)
                except (zipfile.BadZipFile, OSError):
                    continue
                stem = zip_stem(name)
                for info in zf.infolist():
                    if info.is_dir():
                        continue
                    self.entries.setdefault((info.file_size, info.CRC), []).append(
                        (stem, "zip", path, info.filename))
                zf.close()

    def _add_loose(self, setname):
        if setname in self._loose_done:
            return
        self._loose_done.add(setname)
        d = os.path.join(self.zipdir, setname)
        if not os.path.isdir(d):
            return
        for root, _, files in os.walk(d):
            for f in files:
                p = os.path.join(root, f)
                with open(p, "rb") as fh:
                    data = fh.read()
                self.entries.setdefault((len(data), zlib.crc32(data)), []).append(
                    (setname, "file", p, None))

    def find(self, size, crc, prefer):
        for s in prefer:
            self._add_loose(s)
        cands = self.entries.get((size, crc), [])
        if not cands:
            return None
        rank = {s: i for i, s in enumerate(prefer)}
        return sorted(cands, key=lambda c: (rank.get(c[0], len(prefer)), c[0]))[0]

    def read(self, size, crc, prefer, name):
        hit = self.find(size, crc, prefer)
        if hit is None:
            raise SystemExit(f"missing ROM {name} (size {size:#x}, crc {crc:08x}) "
                             f"in {self.zipdir}: looked in every zip, preferring "
                             f"{', '.join(p + '.zip' for p in prefer)}")
        _, kind, path, member = hit
        if kind == "zip":
            with zipfile.ZipFile(path) as zf:
                data = zf.read(member)      # zipfile checks the CRC as it reads
        else:
            with open(path, "rb") as fh:
                data = fh.read()
        if len(data) != size or zlib.crc32(data) != crc:
            raise SystemExit(f"{name}: {path}:{member} does not match its CRC")
        return data, f"{os.path.basename(path)}:{member}" if member else path


# ------------------------------------------------------------- region build
def build_regions(setname, index, log=print):
    """The set's regions in the image's byte order, by name."""
    spec = SETS[setname]
    prefer = [setname] + ([spec["parent"]] if spec["parent"] else [])
    out = {}
    for rname in LAYOUT_ORDER:
        if rname not in spec["regions"]:
            continue
        size, ops = spec["regions"][rname]
        buf = bytearray(size)
        for op in ops:
            kind = op[0]
            if kind == "C":
                _, off, data = op
                buf[off:off + len(data)] = data
                log(f"    {rname:<8} {off:#09x} C {len(data)} constant bytes")
                continue
            if kind == "I":
                _, (na, ca), (nb, cb), off, length = op
                a, wa = index.read(length, ca, prefer, na)
                b, wb = index.read(length, cb, prefer, nb)
                end = off + 2 * length
                if end > size:
                    raise SystemExit(f"{setname}:{rname}: {na}/{nb} overrun the region")
                buf[off:end:2] = a
                buf[off + 1:end:2] = b
                log(f"    {rname:<8} {off:#09x} I {na:<20} {ca:08x} <- {wa}")
                log(f"    {rname:<8} {off + 1:#09x} I {nb:<20} {cb:08x} <- {wb}")
                continue
            if kind == "P":
                _, name, crc, off, length, src, n = op
                data, where = index.read(length, crc, prefer, name)
                if off + n > size:
                    raise SystemExit(f"{setname}:{rname}: {name} overruns the region")
                buf[off:off + n] = data[src:src + n]
                log(f"    {rname:<8} {off:#09x} P {name:<20} {crc:08x} [{src:#x}+{n:#x}] <- {where}")
                continue
            _, name, crc, off, length = op
            data, where = index.read(length, crc, prefer, name)
            if kind == "L" or kind == "W":
                end = off + length
                if end > size:
                    raise SystemExit(f"{setname}:{rname}: {name} overruns the region")
                buf[off:end] = data
                if kind == "W":
                    buf[off:end:2], buf[off + 1:end:2] = data[1::2], data[0::2]
            elif kind == "B":
                end = off + 2 * length - 1
                if end > size:
                    raise SystemExit(f"{setname}:{rname}: {name} overruns the region")
                buf[off:end:2] = data
            else:
                raise AssertionError(kind)
            log(f"    {rname:<8} {off:#09x} {kind} {name:<20} {crc:08x} <- {where}")
        if spec["game"] in FILE_FORM:
            form = FILE_FORM[spec["game"]].get(rname)
            if form:
                buf = form(buf)
                log(f"    {rname:<8} in the file's form ({form.__name__}), unpacked as it loads")
            elif rname in MAME_INIT.get(spec["game"], {}):
                log(f"    {rname:<8} as loaded, made MAME's at start-up as it loads")
        else:
            form = BOARD_FORM.get(spec["game"], {}).get(rname)
            if form:
                buf = form(buf)
                log(f"    {rname:<8} in the board's form ({form.__name__})")
            elif rname in MAME_INIT.get(spec["game"], {}):
                log(f"    {rname:<8} as loaded, made MAME's at start-up as it loads")
        out[rname] = bytes(buf)
    return out


def layout(setname):
    """[(region, offset, size)] for the set, packed in LAYOUT_ORDER."""
    spec = SETS[setname]
    pos, table = 0, []
    for rname in LAYOUT_ORDER:
        if rname in spec["regions"]:
            size = spec["regions"][rname][0]
            table.append((rname, pos, size))
            pos += size
    expect = OFFSETS[spec["game"]]
    for rname, off, _ in table:
        if rname in expect and expect[rname] != off:
            raise SystemExit(f"{setname}: {rname} packs to {off:#x}, the board expects {expect[rname]:#x}")
    return table


def build_image(setname, regions):
    table = layout(setname)
    img = bytearray(table[-1][1] + table[-1][2])
    for rname, off, size in table:
        data = regions[rname]
        if len(data) != size:
            raise SystemExit(f"{rname} is {len(data):#x}, not {size:#x}")
        img[off:off + size] = data
    game = SETS[setname]["game"]
    if game in MARK:
        if any(img[MARK_AT:0x200000]):
            raise SystemExit(f"{setname}: the marker's place is not zero")
        img[MARK_AT:MARK_AT + 2] = MARK[game].to_bytes(2, "little")
    return bytes(img)


# -------------------------------------------------------------------- main
def expand_sets(arg):
    if arg == "all":
        return list(SETS)
    names = arg.split(",")
    for n in names:
        if n not in SETS:
            raise SystemExit(f"unknown set {n!r}; known: {', '.join(SETS)}")
    return names


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("set", help="set name, comma list, or 'all'")
    ap.add_argument("zipdir", help="directory holding the MAME zips")
    ap.add_argument("outdir", help="output directory (keep it under build/)")
    ap.add_argument("--regions", action="store_true",
                    help="write <set>_<region>.bin per region instead of <set>.rom")
    ap.add_argument("--layout", action="store_true", help="print each set's layout and stop")
    ap.add_argument("-q", "--quiet", action="store_true")
    a = ap.parse_args()

    if a.layout:
        for s in expand_sets(a.set):
            print(f"{s}: game id {SETS[s]['game']}")
            for rname, off, size in layout(s):
                print(f"    {rname:<8} {off:#09x} {size:#09x}")
        return 0

    index = RomIndex(os.path.expanduser(a.zipdir))
    os.makedirs(a.outdir, exist_ok=True)
    log = (lambda *x: None) if a.quiet else print
    for s in expand_sets(a.set):
        print(f"{s}: game id {SETS[s]['game']}")
        regions = build_regions(s, index, log)
        if a.regions:
            for rname in LAYOUT_ORDER:
                if rname not in regions:
                    continue
                p = os.path.join(a.outdir, f"{s}_{rname}.bin")
                with open(p, "wb") as f:
                    f.write(regions[rname])
                print(f"  {p}  {len(regions[rname]):#x}")
        else:
            img = build_image(s, regions)
            p = os.path.join(a.outdir, f"{s}.rom")
            with open(p, "wb") as f:
                f.write(img)
            print(f"  {p}  {len(img)} bytes  sha1 {hashlib.sha1(img).hexdigest()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
