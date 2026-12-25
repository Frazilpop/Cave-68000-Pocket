// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 (Pocket) — whole-board harness.
//
//   tb_ddonpach <set.rom> <game id> <frames> <outdir> [dump frames, comma list]
//          [--rom-lat N] [--spr-lat N] [--fb-lat N] [--all-frames]
//          [--trace file] [--trace-count N] [--trace-data-only] [--ss-measure]
//          [--prog file --replay N] [--wav file] [--ymz-log file] [--ymz-trace file]
//          [--oki-log file] [--oki-samples prefix] [--z80-log file]
//          [--press list] [--rapid N] [--inputs-log] [--volume N] [--gain N]
//          [--anz-file analogizer.bin] [--anz-raw] [--anz-pad snes|nes|db15]
//          [--anz-cont HEX,HEX]
//          [--underscan list] [--rotation N] [--pix-phase N] [--reset-at F]
//          [--state-save F FILE | --state-load FILE [--load-at F] [--resave FILE]]
//          [--after N]
//
// Hosts cave68000 (through sim/ddonpach/cave68000_sim.sv, which adds the
// region offsets and upstream's DDR burst bookkeeping) with behavioural
// memories:
//
//   SDRAM   the .rom image. Five cache ports (program, samples, the three
//           layers): a line read is taken when rd meets wait_n, and after
//           --rom-lat clocks the line's four 16-bit words come back one a
//           clock. Optimistic: no contention, no refresh.
//   sprite  the same image, as upstream's DDR held it: a burst of 16 or 32
//           64-bit words, the first --spr-lat clocks after the request.
//   frame   upstream's DDR pages for the sprite frame buffer: burst reads
//   buffer  after --fb-lat clocks, masked writes taken one beat a clock.
//   EEPROM  64 words, seeded from the image's EEPROM region (as upstream's
//           write-back cache read it: the region's bytes big-endian).
//
// Three clocks in one time base of half 96 MHz periods: clk every period,
// clk_cpu every third (32 MHz, rising with clk, as one PLL gives them),
// clk_vid by an accumulator at 28/96.
//
// Writes frame_NNNNN.ppm (320 x 240, as the board puts it out) for each
// requested frame, and one line per frame to stats.csv. Frames count from 1
// at the first vblank, as MAME's frame notifier does. stats.csv's as_clk is
// the clk_cpu clocks the 68000 held AS that frame: with bus_cycles, what its
// bus cycles cost beyond the shortest. AS_HIST=1 prints how long AS was held,
// cycle by cycle, at the end.
//
// --trace writes the 68000's bus in tools/mame_cave_bus_trace.lua's format:
// one line per bus cycle, at the end of the cycle; interrupt acknowledges
// (FC 7) are left out, as MAME has none on the program bus. With
// --trace-data-only, every access to 000400-0fffff (the program) is left out,
// as the Lua script's data-only mode does.
//
// --prog overlays the image's program region with a file (from 0).
// --replay N is for tools/pocket/cave_dump_loader.py's programs, which copy
// MAME's dump of picture N into the board and then spin at 000500: at the
// first fetch there the harness presses pause (the 68000 halts; the sprite
// frame buffer swaps at every vblank, so the loaded list is drawn and shown
// each frame), lets three whole frames go by, and writes the fourth as
// frame_N.ppm, with the sprite layer on screen in it as sprites_N.bin
// (320 x 240 little-endian u16, priority << 14 | colour << 8 | pen, 0 =
// transparent, as the dump's sprite_bitmap.bin). <frames> is then a limit.
//
// --wav writes the sound, one sample per snd_sample (mono, 16-bit, at the
// chip's clock / 192 as MAME keeps it: 88200 Hz, 83333 on gaia). --ymz-log
// writes what the 68000 told the YMZ280B in tools/mame_cave_ymz.lua's
// format, with each access's time put in the middle of the sample it lands
// on – the next one begun (a write made while one is being worked on waits
// for it, as does one on the very clock a sample begins; '+' marks those) –
// so sim/ymz280b's model can play the board's own run back (model_vs_mame
// --true-rate). stats.csv gains the most clk_cpu clocks a sample took that
// frame (of 362.8) and the samples that came late. --ymz-trace writes one
// line per access, clocks in clk_cpu from reset: "<clock> <sample it lands
// on> <clocks since the last sample begun> W <reg> <data> | S, then '+' (it
// waits), 'b' (on the clock a sample begins) and, for a write, "applied
// <clock>" – the clock the chip took it into its registers.
//
// Built with CAVE_OKI (sim/ddonpach/build.sh --oki), the board plays
// DonPachi's two OKI M6295s instead. --oki-log writes the 68000's command
// bytes and NMK112 bank writes in tools/mame_cave_oki.lua's format, each
// access's time put in the middle of OKI 1's sample it lands on (one on the
// clock a sample begins lands after it), so tools/pocket/oki_model.py can
// play the board's own run back; --oki-samples writes each chip's samples
// as the board made them, PREFIX.0 and PREFIX.1, int32 as the model's --out.
//
// Built with CAVE_Z80 (sim/ddonpach/build.sh --z80), the board plays Air
// Gallet's and Sailor Moon's Z80 sound board (rtl/cave/SoundZ80.sv), whose
// ROM's first 16 KB the harness streams past the board before reset as the
// loader would. With CAVE_PWR beside it (--pwr), Power Instinct 2's and
// Gogetsuji Legends' board: four layers, a YM2203, the ROM's first 32 KB. --z80-log writes its Z80's accesses in
// tools/mame_cave_z80.lua's format – the I/O ports (Z), the memory at
// 4000-ffff (M), and the 68000's at b8006c-b8006f (C) – at the time each was
// made from the sound board's reset (MAME's time 0), the Z80's less the
// clocks it was behind its own time; --oki-samples then also writes
// PREFIX_ym.raw, the YM2151's samples (int16 left and right, 62,500 Hz).
//
// --press holds inputs down over frame ranges, as tools/mame_cave_screens.lua's
// PRESS does and by the same MAME field names: "400-405:Coin 1,600-605:1
// Player Start". "Pause" (the harness's own, not MAME's) holds the board's
// pause, as the Pocket's menu does. An input pressed for frames A-B is set at the end of frame A
// (where MAME's notifier sets it) and let go at the end of frame B + 1.
//
// In tb_pocket, --press also takes the Pocket's own keys, "K1 R", "K2 Select"
// (K1/K2 and Up, Down, Left, Right, A, B, X, Y, L, R, Select, Start: the
// bits of cont_key): with any of them in the plan the players' controls go
// through the shell's pocket_inputs (key1, key2), as on the Pocket, in
// place of the board's words, so "K1 Select" is the coin and "K1 Start"
// start; a key pressed from frame 0 is down from power-on, through the
// board's reset. --rapid N sets the Rapid Shot setting (0 R, 1 X, 2 R and X, 3
// Off). --inputs-log writes inputs.csv: the board's p1 and p2 at every
// change, with the frame and the line it changed on. --volume N sets the
// Volume setting (0 Balanced, the shell's pocket_volume gain for the game into
// the board's mix; 1 Original, MAME's levels, the default here so that the
// sound compares with MAME's); --pocket builds only, as --rapid. --gain N
// gives the board harness's mix a gain of its own (1024 = 1.0, the default).
//
// Built with -DANALOGIZER (sim/ddonpach/build.sh --anz, build/obj_anz/), the
// shell's pocket_analogizer is on the board's raster. --anz-file writes the
// file's first four bytes to 0xF7000000 as APF's bridge does, the first byte
// in [31:24] (none: the Analogizer off), before reset. --anz-raw writes
// anz_NNNNN.raw beside each frame_NNNNN.ppm: the cartridge pins at every
// clk_vid edge over the last two frames (the scandoubler's picture runs a
// line past the board's), five bytes an edge – bank3,
// bank2, bank1, {pin31_dir, pwroff, pin30_dir, pin30, bank3_dir,
// bank2_dir, bank1_dir, bank0_dir} and {pin31, 3'b0, bank0[7:4]} – for
// tools/pocket/check_analogizer.py.
// --anz-pad puts two pads of that kind on the SNAC port, answering its latch
// and clock as the pads' shift registers do, and from frame 20 presses each
// button in turn for four frames (pad 2 the next button in the list):
// anz_keys.csv has, at the end of every frame, the buttons held and the
// players' controls (key1, key2) as pocket_analogizer gives them.
// --anz-cont is the Pocket's own controls (cont1_key, cont2_key). At the end
// the harness prints the word pocket_analogizer took and the clocks on which
// the pins, the Analogizer off, differed from the template's tie-offs.
//
// Built with -DAPF_VIDEO (sim/ddonpach/build.sh --pocket [--z80] --video), the
// shell's pocket_video drives the Pocket's video bus from the board's raster
// and release 1.2.0's stands beside it. Underscan (Docked) is on from line 100
// of frame A to line 100 of frame B for each A-B of --underscan ("20-40,60-80"),
// so it always changes in the middle of a picture. --rotation N is Screen
// Rotation, --pix-phase N (0-3) which of clk_vid's four edges the 7 MHz clock
// rises on, --reset-at F resets the board for 64 clocks on line 100 of frame F.
// Every 7 MHz clock is checked: a frame without the border is 1.2.0's to the
// bit; one with it is 322 x 241, the picture inside 1.2.0's dot for dot and
// the rest black, on slot 4 (or 5, for 224 lines); in both the syncs are
// 1.2.0's, HS two clocks or more clear of DE, and the bus black outside DE but
// for the slot word. The frame that begins at power-on or a reset has no VS
// before it, so its size is not checked, only that it is 1.2.0's. The last
// frame with the border goes to underscan.ppm, and a failure makes the exit
// status 1.
//
// --ss-measure writes ssm.csv, what the save states' clean point rests on:
// a line at each sprite draw's start for the interval since the draw before
// it – the bank that draw read and the 68000's writes into it before the
// 013's swap (register 0x08) and after it (wr_before_swap, wr_in_window);
// the swaps in the interval and the first one's raster line, whether in
// vblank, whether the draw before had finished (the harness's view and
// cave68000's swap_clean), the coin and service stretchers running, the
// bank the registers then pointed at; the window (clk_cpu clocks from the
// swap to this draw's start) and the swap's clocks after Main's vblank rise;
// the draw before's length and the swap's clear (clk); and, from the last
// vblank rise, the clk clocks to the layers' first request into their
// caches and to the caches' first read out to the memory (-1: none in it);
// and the clk_cpu clocks from the swap to the window's first write into that
// bank and into any of sprite RAM.
//
// Save states, through the board's state window (rtl/top/cave68000_state.sv):
//   --state-save F FILE  asks for a clean point from frame F, reads the state
//                        out (a word every 16 clk_cpu clocks) into FILE, and
//                        lets go; FILE.tb gets the frame it let go in. If no
//                        frame qualifies in 120 the engine answers an error,
//                        printed, and the run goes on to <frames>
//   --state-load FILE    writes FILE into the board from frame --load-at (30)
//   --resave FILE        (with --state-load) reads the state back before it
//                        lets go
//   --save2 K FILE       another save K frames after the let-go (what has
//                        drifted between two runs, region by region);
//                        through the Pocket's side with --bridge
//   --after N            run N frames after the let-go (default 300), writing
//                        after.txt: a line a frame from the let-go, the frame,
//                        the picture's CRC and the sound's over every clk_cpu
//                        clock (snd), so two runs can be compared line by line.
//                        sound.txt beside it has the sound's CRC again in
//                        windows of a frame's 557,056 clk_cpu counted from
//                        the let-go, not cut at the picture's frames: a wake
//                        restarts the raster a clock off, which moves
//                        after.txt's cut and not the sound
//   --snd-changes FILE   every change of the sound from the let-go: the
//                        clk_cpu since it, and the sample
//   --bridge             the saves and loads through the Pocket's side,
//                        pocket/src/fpga/core/pocket_state.sv (a model of its
//                        own, on clk_cpu and a clk_74a of 74.25 MHz), with the
//                        commands and the 0x4 window as the Pocket's bridge
//                        gives them: a pair of words read or written every
//                        --bridge-period clocks of clk_74a (75, its fastest),
//                        a pause of 40,000 after each 4 KB with the last pair
//                        read again; --bridge-reset holds the Pocket's reset
//                        over a load's file until after it (a wake),
//                        --bridge-menu saves from under the menu's pause (the
//                        menu open from 5 frames before the ask to the
//                        let-go), --bridge-short BYTES sends only that much of
//                        a load's file. Every window word's clocks are timed
//                        against the engine's 13 and the slowest printed.
//                        --bridge-before LIST sends these before the load's
//                        own file, each --bridge-gap frames (3) after the
//                        last: a path (that file whole: another set's, to be
//                        refused), short:BYTES (the load's file cut there),
//                        twice (all of it two times over) or abandon (all of
//                        it, and no Savestate Load). Each must end in an
//                        error, and the load after them go as it goes alone.
//                        --bridge-reset-in N asks for Reset Game N clocks of
//                        clk_cpu after a save's Savestate Start;
//                        --bridge-late N the --resave's Savestate Start N
//                        clocks after the first vblank from the load's ok,
//                        in the lines before it lets go
// The --press plan follows the saving run's frames: in the loaded run it is
// off until the let-go, and then offset by the saving run's let-go frame
// (FILE.tb). A save prints the frame, line, N, PC and voices playing it froze
// with; the bus words that found no DTACK are counted.
//
// Built with -DPOCKET_MEM (sim/ddonpach/build.sh --pocket, binary tb_pocket)
// the harness hosts sim/ddonpach/cave68000_psim.sv instead: the board behind
// its Pocket adapters, on kaneko_sdram and an SDRAM model holding the image
// (loaded here before reset, the EEPROM region also streamed past the board
// as the loader would), and on pocket_psram_rows and a PSRAM model per frame
// buffer chip. --rom-lat, --spr-lat and --fb-lat do nothing there; stats.csv's
// spr_bursts column counts sprite lines, fb_rd_bursts and fb_wr_beats the
// rows read and written. The board is released once both memories are ready,
// and the PSRAMs' measured latencies and the models' protocol violations are
// printed at the end.

#ifdef POCKET_MEM
#ifndef DL_BITS
#define DL_BITS 25      // the dl port's word address, [25:1]: the SDRAM's 64 MB
#endif
#include "Vcave68000_psim.h"
#include "Vcave68000_psim___024root.h"
typedef Vcave68000_psim Top;
#else
#include "Vcave68000_sim.h"
typedef Vcave68000_sim Top;
#include "Vcave68000_sim___024root.h"
#endif
#include "verilated.h"
#include "Vbridge.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <vector>
#include <deque>
#include <set>
#include <algorithm>
#include <sys/stat.h>

// Air Gallet's and Sailor Moon's files with the marker word at 0x080000 (1 or 2)
// hold the chips as they are: what pocket_rom_loader's UNPACK writes to SDRAM
// from them, word for word, so the harness holds what the card does. A file
// without the marker is what SDRAM holds already. Power Instinct 2's and
// Gogetsuji Legends' hold their sprites as the chips do, always.
static void unpack_image(std::vector<uint8_t>& rom, int game) {
    auto w16 = [&](size_t b) { return (uint16_t)(rom[b] | rom[b + 1] << 8); };
    if (game == 7 || game == 8) {                       // pwrinst2_decrypt_cb's words, a tile at a time
        for (size_t t = 0x11a0080; t < rom.size(); t += 128) {
            uint8_t src[128];
            std::copy(rom.begin() + t, rom.begin() + t + 128, src);
            for (int i = 0; i < 128; i++) {
                int j = (i >> 2 & 1) << 6 | (i >> 4 & 1) << 5 | (i >> 6 & 1) << 4 | (i >> 1 & 1) << 3 |
                        (i >> 3 & 1) << 2 | (i >> 5 & 1) << 1 | (i & 1);
                rom[t + j] = src[i];
            }
        }
        return;
    }
    const uint16_t mark = w16(0x080000);
    if (!((game == 9 && mark == 1) || (game == 10 && mark == 2))) return;
    rom[0x080000] = rom[0x080001] = 0;
    const size_t l2 = game == 9 ? 0xb80080 : 0xc80080, spr = game == 9 ? 0xf80080 : 0x2080080;
    for (size_t b = l2; b < spr; b += 2) {              // the 6-bit layer: {d, p} -> the board's 8bpp
        const uint8_t d = rom[b + 1];
        rom[b + 1] = ((b - l2) & 2) ? (uint8_t)(((d >> 4 & 3) << 6) | ((d >> 6 & 3) << 2))
                                    : (uint8_t)(((d & 3) << 6) | ((d >> 2 & 3) << 2));
    }
    if (game != 10) return;
    static const int bits[20] = {15, 10, 12, 6, 11, 1, 13, 3, 16, 17, 2, 5, 14, 7, 18, 8, 4, 19, 9, 0};
    std::vector<uint8_t> src(rom.begin() + spr, rom.begin() + spr + 0x400000);
    for (size_t a = 0; a < src.size(); a += 2) {        // sailormn_decrypt_cb, a word at a time
        size_t i = a & ~(size_t)0xfffff;
        for (int k = 0; k < 20; k++) i |= ((a >> (19 - k)) & 1) << bits[k];
        i ^= 0x950c4;
        rom[spr + i] = src[a]; rom[spr + i + 1] = src[a + 1];
    }
}

#ifdef APF_VIDEO
// The Pocket's video bus, a clock at a time, beside release 1.2.0's
struct ApfVideo {
    typedef std::vector<std::vector<uint32_t>> Pic;
    bool wide = false;
    int high = 240, top = 1, slot_on = 4, slot_off = 0;
    bool whole = false;                // the frame under way began at a VS with nothing cut since
    bool on = false;                   // it should have the border
    bool cut = false;                  // the board is in reset
    Pic pic, ref, last;
    std::vector<uint32_t> line, rline;
    bool de_d = false, rde_d = false;
    int since_hs = 99, since_de = 99, hs_n = 0;
    long clocks = 0, plain = 0, bordered = 0, skipped = 0, lit = 0, bad = 0;
    void fail(int frame, const char* what, long a = 0, long b = 0) {
        if (bad++ < 20) fprintf(stderr, "video: frame %d: %s (%ld, %ld)\n", frame, what, a, b);
    }
    void end(int frame) {
        if (!whole) { skipped++; return; }
        const int w = on ? 322 : 320, h = on ? 241 : high, dx = on ? 1 : 0, dy = on ? top : 0;
        if ((int)pic.size() != h) return fail(frame, "lines in the frame, expected", pic.size(), h);
        if ((int)ref.size() != high) return fail(frame, "lines in 1.2.0's frame, expected", ref.size(), high);
        if (hs_n != 272) fail(frame, "HS pulses, expected", hs_n, 272);
        for (int y = 0; y < h; y++) {
            if ((int)pic[y].size() != w) return fail(frame, "dots in line", pic[y].size(), y);
            for (int x = 0; x < w; x++) {
                const int px = x - dx, py = y - dy;
                const bool in = px >= 0 && px < 320 && py >= 0 && py < high;
                if (pic[y][x] != (in ? ref[py][px] : 0)) return fail(frame, "dot differs at", x, y);
                if (in && pic[y][x]) lit++;
            }
        }
        (on ? bordered : plain)++;
        if (on) last = pic;
    }
    void step(uint32_t rgb, bool de, bool hs, bool vs, uint32_t rrgb, bool rde, bool rhs, bool rvs,
              bool underscan, int frame) {
        clocks++;
        if (hs != rhs || vs != rvs) fail(frame, "the syncs are not 1.2.0's", hs, vs);
        if (vs) {
            end(frame);
            pic.clear(); ref.clear(); line.clear(); rline.clear();
            whole = true; hs_n = 0;
            on = wide && underscan;
        }
        if (!cut && !on && (rgb != rrgb || de != rde)) fail(frame, "the bus is not 1.2.0's", rgb, rrgb);
        since_hs = hs ? 0 : since_hs + 1;
        since_de = de ? 0 : since_de + 1;
        hs_n += hs;
        if (whole && (hs || (de && !de_d)) && since_hs < 2 && since_de < 2) fail(frame, "HS against DE", since_hs, since_de);
        if (whole && !de && rgb != (de_d ? (uint32_t)(on ? slot_on : slot_off) << 13 : 0u))
            fail(frame, "the bus outside DE", rgb, de_d);
        if (de) line.push_back(rgb);
        else if (de_d) { pic.push_back(line); line.clear(); }
        if (rde) rline.push_back(rrgb);
        else if (rde_d) { ref.push_back(rline); rline.clear(); }
        de_d = de; rde_d = rde;
    }
    bool report(const std::string& dir) {
        if (!last.empty()) {
            FILE* f = fopen((dir + "/underscan.ppm").c_str(), "wb");
            fprintf(f, "P6\n322 241\n255\n");
            for (auto& l : last)
                for (uint32_t c : l) { fputc(c >> 16, f); fputc(c >> 8 & 255, f); fputc(c & 255, f); }
            fclose(f);
        }
        fprintf(stderr, "video: %ld clocks; %ld frames as 1.2.0's, %ld with the border, %ld cut short; "
                "%ld dots lit; %ld failures: %s\n", clocks, plain, bordered, skipped, lit, bad, bad ? "FAIL" : "PASS");
        return bad == 0;
    }
};
#endif

int main(int argc, char** argv) {
    if (argc < 5) {
        fprintf(stderr, "usage: %s set.rom game frames outdir [dumps] [--rom-lat N] [--spr-lat N] [--fb-lat N]"
                        " [--all-frames] [--trace file] [--trace-count N] [--trace-data-only]\n", argv[0]);
        return 2;
    }
    const char* rom_path = argv[1];
    int game   = atoi(argv[2]);
    int frames = atoi(argv[3]);
    std::string outdir = argv[4];
    std::set<int> dumps;
    int rom_lat = 10, spr_lat = 12, fb_lat = 12;
    bool all_frames = false;
    const char* trace_path = nullptr;
    long trace_count = 0;
    bool trace_data_only = false;
    bool ss_measure = false;
    const char* prog_path = nullptr;
    int replay = -1;
    const char* wav_path = nullptr;
    const char* oki_log_path = nullptr;
    const char* oki_samples_path = nullptr;
    const char* z80_log_path = nullptr;
    const char* ymz_log_path = nullptr;
    const char* ymz_trace_path = nullptr;
#ifdef ANALOGIZER
    const char* anz_file = nullptr;
    bool anz_raw = false;
    std::string anz_pad;
    unsigned anz_cont1 = 0, anz_cont2 = 0;
#endif
#ifdef APF_VIDEO
    std::vector<std::pair<int, int>> usc_plan;
    int rot_set = 0, pix_phase = 0, reset_at = -1;
#endif
    const char* save_path = nullptr;
    const char* load_path = nullptr;
    const char* resave_path = nullptr;
    const char* save2_path = nullptr;
    int save2_k = -1;
    int save_frame = -1, load_frame = 30, after_frames = 300;
    bool bridge = false, br_reset = false, br_menu = false;
    const char* snd_chg_path = nullptr;
    int br_period = 75;
    long br_short = -1, br_reset_in = -1, br_late = -1;
    int br_gap = 3;
    std::vector<std::string> br_before;
    struct Press { int from, to, port, bit; };     // port 0 p1, 1 p2, 2 coin, 3 start, 4 service, 5 pause, 6 key1, 7 key2
    int rapid_set = 0, volume_set = 1, gain_set = 1024;
    bool inputs_log = false, use_keys = false;
    std::vector<Press> presses;
    auto parse_presses = [&](const char* list) -> bool {
        static const struct { const char* name; int port, bit; } fields[] = {
            {"P1 Up", 0, 0}, {"P1 Down", 0, 1}, {"P1 Left", 0, 2}, {"P1 Right", 0, 3},
            {"P1 Button 1", 0, 4}, {"P1 Button 2", 0, 5}, {"P1 Button 3", 0, 6},
            {"P1 Button 4", 0, 7},
            {"P2 Up", 1, 0}, {"P2 Down", 1, 1}, {"P2 Left", 1, 2}, {"P2 Right", 1, 3},
            {"P2 Button 1", 1, 4}, {"P2 Button 2", 1, 5}, {"P2 Button 3", 1, 6},
            {"P2 Button 4", 1, 7},
            {"Coin 1", 2, 0}, {"Coin 2", 2, 1},
            {"1 Player Start", 3, 0}, {"2 Players Start", 3, 1},
            {"Service Mode", 4, 0},
            {"Pause", 5, 0},                    // the Pocket's menu open; not MAME's
#ifdef POCKET_MEM
            // the Pocket's keys, cont_key's bits (through pocket_inputs)
            {"K1 Up", 6, 0}, {"K1 Down", 6, 1}, {"K1 Left", 6, 2}, {"K1 Right", 6, 3},
            {"K1 A", 6, 4}, {"K1 B", 6, 5}, {"K1 X", 6, 6}, {"K1 Y", 6, 7},
            {"K1 L", 6, 8}, {"K1 R", 6, 9}, {"K1 Select", 6, 14}, {"K1 Start", 6, 15},
            {"K2 Up", 7, 0}, {"K2 Down", 7, 1}, {"K2 Left", 7, 2}, {"K2 Right", 7, 3},
            {"K2 A", 7, 4}, {"K2 B", 7, 5}, {"K2 X", 7, 6}, {"K2 Y", 7, 7},
            {"K2 L", 7, 8}, {"K2 R", 7, 9}, {"K2 Select", 7, 14}, {"K2 Start", 7, 15},
#endif
        };
        std::string s = list;
        size_t p = 0;
        while (p < s.size()) {
            size_t q = s.find(',', p);
            if (q == std::string::npos) q = s.size();
            std::string item = s.substr(p, q - p);
            p = q + 1;
            int a, b, used = 0;
            if (sscanf(item.c_str(), "%d-%d:%n", &a, &b, &used) < 2 || !used) return false;
            std::string name = item.substr(used);
            bool found = false;
            for (auto& f : fields)
                if (name == f.name) {
                    presses.push_back({a, b, f.port, f.bit}); found = true;
                    if (f.port >= 6) use_keys = true;
                }
            if (!found) { fprintf(stderr, "--press: no input called %s\n", name.c_str()); return false; }
        }
        return true;
    };
    for (int i = 5; i < argc; i++) {
        if (!strcmp(argv[i], "--rom-lat") && i + 1 < argc)          rom_lat = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--spr-lat") && i + 1 < argc)     spr_lat = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--fb-lat") && i + 1 < argc)      fb_lat  = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--all-frames"))                   all_frames = true;
        else if (!strcmp(argv[i], "--trace") && i + 1 < argc)       trace_path = argv[++i];
        else if (!strcmp(argv[i], "--trace-count") && i + 1 < argc) trace_count = atol(argv[++i]);
        else if (!strcmp(argv[i], "--trace-data-only"))              trace_data_only = true;
        else if (!strcmp(argv[i], "--ss-measure"))                   ss_measure = true;
        else if (!strcmp(argv[i], "--prog") && i + 1 < argc)        prog_path = argv[++i];
        else if (!strcmp(argv[i], "--replay") && i + 1 < argc)      replay = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--wav") && i + 1 < argc)         wav_path = argv[++i];
        else if (!strcmp(argv[i], "--oki-log") && i + 1 < argc)     oki_log_path = argv[++i];
        else if (!strcmp(argv[i], "--oki-samples") && i + 1 < argc) oki_samples_path = argv[++i];
        else if (!strcmp(argv[i], "--z80-log") && i + 1 < argc)     z80_log_path = argv[++i];
        else if (!strcmp(argv[i], "--ymz-log") && i + 1 < argc)     ymz_log_path = argv[++i];
        else if (!strcmp(argv[i], "--ymz-trace") && i + 1 < argc)   ymz_trace_path = argv[++i];
#ifdef ANALOGIZER
        else if (!strcmp(argv[i], "--anz-file") && i + 1 < argc)    anz_file = argv[++i];
        else if (!strcmp(argv[i], "--anz-raw"))                      anz_raw = true;
        else if (!strcmp(argv[i], "--anz-pad") && i + 1 < argc)     anz_pad = argv[++i];
        else if (!strcmp(argv[i], "--anz-cont") && i + 1 < argc)
            sscanf(argv[++i], "%x,%x", &anz_cont1, &anz_cont2);
#endif
#ifdef APF_VIDEO
        else if (!strcmp(argv[i], "--underscan") && i + 1 < argc) {
            const char* q = argv[++i];
            int a, b, used;
            while (sscanf(q, "%d-%d%n", &a, &b, &used) == 2) {
                usc_plan.push_back({a, b});
                q += used;
                if (*q == ',') q++;
            }
        }
        else if (!strcmp(argv[i], "--rotation") && i + 1 < argc)    rot_set = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--pix-phase") && i + 1 < argc)   pix_phase = atoi(argv[++i]) & 3;
        else if (!strcmp(argv[i], "--reset-at") && i + 1 < argc)    reset_at = atoi(argv[++i]);
#endif
        else if (!strcmp(argv[i], "--state-save") && i + 2 < argc) { save_frame = atoi(argv[++i]); save_path = argv[++i]; }
        else if (!strcmp(argv[i], "--state-load") && i + 1 < argc) load_path = argv[++i];
        else if (!strcmp(argv[i], "--load-at") && i + 1 < argc)    load_frame = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--resave") && i + 1 < argc)     resave_path = argv[++i];
        else if (!strcmp(argv[i], "--after") && i + 1 < argc)      after_frames = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--save2") && i + 2 < argc)     { save2_k = atoi(argv[++i]); save2_path = argv[++i]; }
        else if (!strcmp(argv[i], "--bridge"))                      bridge = true;
        else if (!strcmp(argv[i], "--bridge-period") && i + 1 < argc) br_period = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--snd-changes") && i + 1 < argc) snd_chg_path = argv[++i];
        else if (!strcmp(argv[i], "--bridge-reset"))                br_reset = true;
        else if (!strcmp(argv[i], "--bridge-menu"))                 br_menu = true;
        else if (!strcmp(argv[i], "--bridge-short") && i + 1 < argc) br_short = atol(argv[++i]);
        else if (!strcmp(argv[i], "--bridge-gap") && i + 1 < argc)  br_gap = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--bridge-reset-in") && i + 1 < argc) br_reset_in = atol(argv[++i]);
        else if (!strcmp(argv[i], "--bridge-late") && i + 1 < argc) br_late = atol(argv[++i]);
        else if (!strcmp(argv[i], "--bridge-before") && i + 1 < argc) {
            std::string l = argv[++i];
            for (size_t a = 0, b; a < l.size(); a = b + 1) {
                b = std::min(l.find(',', a), l.size());
                if (b > a) br_before.push_back(l.substr(a, b - a));
            }
        }
        else if (!strcmp(argv[i], "--press") && i + 1 < argc) {
            if (!parse_presses(argv[++i])) return 2;
        }
        else if (!strcmp(argv[i], "--rapid") && i + 1 < argc)       rapid_set = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--volume") && i + 1 < argc)      volume_set = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--gain") && i + 1 < argc)        gain_set = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--inputs-log"))                   inputs_log = true;
        else {
            std::string s = argv[i];
            size_t p = 0;
            while (p < s.size()) {
                size_t q = s.find(',', p);
                if (q == std::string::npos) q = s.size();
                if (q > p) dumps.insert(atoi(s.substr(p, q - p).c_str()));
                p = q + 1;
            }
        }
    }
    mkdir(outdir.c_str(), 0755);

    // -------------------------------------------------------------- memories
    std::vector<uint8_t> rom;
    {
        FILE* f = fopen(rom_path, "rb");
        if (!f) { perror(rom_path); return 1; }
        fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
        rom.resize(n);
        if (fread(rom.data(), 1, n, f) != (size_t)n) { perror("read"); return 1; }
        fclose(f);
    }
    const size_t image_bytes = rom.size();
    rom.resize(64u << 20, 0);
    unpack_image(rom, game);
    if (prog_path) {
        FILE* f = fopen(prog_path, "rb");
        if (!f) { perror(prog_path); return 1; }
        size_t n = fread(rom.data(), 1, 16u << 20, f);
        fclose(f);
        fprintf(stderr, "program region: %zu bytes from %s\n", n, prog_path);
    }
    auto rom16 = [&](uint32_t byte) -> uint16_t {      // little-endian, as SDRAM holds the file
        byte &= (64u << 20) - 2;
        return (uint16_t)rom[byte] | ((uint16_t)rom[byte + 1] << 8);
    };
    auto rom64 = [&](uint32_t byte) -> uint64_t {
        uint64_t v = 0;
        byte &= (64u << 20) - 8;
        for (int k = 7; k >= 0; k--) v = (v << 8) | rom[byte + k];
        return v;
    };
    // upstream's DDR pages 0x121 (four 512 KB pages); the address bits above
    // the pages are the base, the same for every access
    std::vector<uint64_t> fbmem(1u << 18, 0);
    uint16_t ee[64];

    Verilated::commandArgs(argc, argv);
    Top* t = new Top;

    t->game = game;
    t->rst = 1; t->rst_cpu = 1; t->rst_vid = 1; t->rom_loaded = 0;
    t->p1 = 0; t->p2 = 0; t->coin = 0; t->start = 0; t->service = 0; t->pause = 0;
#ifdef POCKET_MEM
    t->keys = use_keys; t->key1 = 0; t->key2 = 0; t->rapid = rapid_set & 3;
    // a key from frame 0 is down from power-on, as a controller's key held
    // through a launch is (pocket_inputs lets it through only once let go)
    if (!load_path)
        for (auto& pr : presses)
            if (pr.from <= 0 && pr.port >= 6) (pr.port == 6 ? t->key1 : t->key2) |= 1u << pr.bit;
    t->volume = volume_set & 1;
    FILE* in_log = inputs_log ? fopen((outdir + "/inputs.csv").c_str(), "w") : nullptr;
    if (in_log) fprintf(in_log, "frame,line,p1,p2\n");
    int in_p1_prev = -1, in_p2_prev = -1;
#else
    t->snd_gain = gain_set & 0xfff;
#endif
    t->dsw = 0xfffb;
    t->ss_rst = 1; t->ss_save = 0; t->ss_go = 0; t->ss_rd = 0; t->ss_wr = 0; t->ss_addr = 0; t->ss_di = 0;
    t->clk = 0; t->clk_cpu = 0; t->clk_vid = 0;
#ifdef APF_VIDEO
    t->clk_pix = 0; t->rot = rot_set; t->underscan = 0;
    int pix_n = 0;
    bool pix_rose = false;
#endif
    t->eval();
#ifdef POCKET_MEM
    {
        // word w of the image at the chip's word cave_sdram puts it at
        auto& sd = t->rootp->cave68000_psim__DOT__sdram_dev__DOT__mem;
        for (uint32_t w = 0; w < (32u << 20); w++)
            sd[(((w >> 10) & 3) << 23) | ((w >> 12) << 10) | (w & 0x3ff)] = rom16(2 * w);
    }
    (void)ee;
#else
    {
        uint32_t off = t->eeprom_offset;
        for (int i = 0; i < 64; i++) ee[i] = (uint16_t)(rom[off + 2 * i] << 8 | rom[off + 2 * i + 1]);
    }
#endif

    // ------------------------------------------------------------- clocking
    uint64_t cyc = 0;          // clk periods
    int vacc = 0;
    bool cpu_rose = false, vid_rose = false;
    // One clk period: the falling half, then the rising half. clk_cpu rises
    // with clk every third period and falls half-way through (at the falling
    // half three halves later); clk_vid toggles when its accumulator wraps,
    // in either half, and rises at most once a period.
    auto half = [&](int clk) -> void {
        if (!clk) cpu_rose = vid_rose = false;     // both halves count: a clk_vid edge may fall in either
        int ph = (int)(cyc % 3);
        t->clk = clk;
        if (clk && ph == 0)  { t->clk_cpu = 1; cpu_rose = true; }
        if (!clk && ph == 2) t->clk_cpu = 0;
        vacc += 56;
        if (vacc >= 192) {
            vacc -= 192;
            t->clk_vid = !t->clk_vid;
            if (t->clk_vid) vid_rose = true;
#ifdef APF_VIDEO
            if (t->clk_vid) {                  // one PLL: clk_pix's edges are clk_vid's
                pix_n = (pix_n + 1) & 3;
                if (pix_n == pix_phase) { t->clk_pix = 1; pix_rose = true; }
                if (pix_n == (pix_phase ^ 2)) t->clk_pix = 0;
            }
#endif
        }
        t->eval();
    };

    // ----------------------------------------------------------- port state
    struct LinePort { bool busy = false; int cnt = 0; uint32_t addr = 0; int beat = 0; };
    LinePort lp[6];            // 0 program, 1 samples, 2-5 layers (5 Power Instinct 2's)
    struct BurstPort { bool busy = false; int cnt = 0; uint32_t addr = 0; int len = 0, beat = 0; };
    BurstPort spr, fbr;
    uint32_t fbw_base = 0;
    struct { bool busy = false; bool rd = false; uint32_t a = 0; } eep;

#ifdef POCKET_MEM
    // power-on: the memories come up (the SDRAM's init, the PSRAMs' power-up
    // and calibration), then the whole image streams past the board as
    // pocket_rom_loader sends it: every word in order, one clock on and one
    // off, at the word address the dl port carries (DL_BITS of it, as the
    // loader drives the port). The SDRAM model already holds the image; the
    // stream is for the EEPROM's seed, which must take the words at its
    // region and no others.
    t->dl_wr = 0;
    {
        uint64_t n = 0;
        while (!(t->sdram_ready && t->psram_ready)) {
            half(0); half(1); cyc++;
            if (++n > 4000000) { fprintf(stderr, "the memories never came up\n"); return 1; }
        }
        fprintf(stderr, "memories ready after %llu clocks; PSRAM latencies chip 0 rd %d (phase %d) wr %d, "
                "chip 1 rd %d (phase %d) wr %d%s\n",
                (unsigned long long)n, t->psram_lats & 7, (t->psram_lats >> 3) & 1, (t->psram_lats >> 4) & 7,
                (t->psram_lats >> 7) & 7, (t->psram_lats >> 10) & 1, (t->psram_lats >> 11) & 7,
                t->psram_cal_fail ? " (CALIBRATION FAILED)" : "");
        const uint32_t words = (uint32_t)(image_bytes / 2);
        for (uint32_t w = 0; w < words; w++) {
            t->dl_wr = 1; t->dl_addr = w & ((1u << DL_BITS) - 1); t->dl_data = rom16(2 * w);
            half(0); half(1); cyc++;
            t->dl_wr = 0;
            half(0); half(1); cyc++;
            if ((w & 0xfffff) == 0xfffff || w + 1 == words)
                fprintf(stderr, "loaded %u of %u words\n", w + 1, words);
        }
    }
#else
    t->prog_wait_n = 1; t->snd_wait_n = 1; t->tile_wait_n = 15;
    t->spr_wait_n = 1; t->fb_wait_n = 1; t->fbr_wait_n = 1; t->ee_wait_n = 1;
    t->dl_wr = 0;
#ifdef CAVE_Z80
    // the sound CPU's first 16 KB past the board, as the loader streams them
    // (build_rom.py's z80 region at 0x400080), or its 32 KB (at 0x300080)
#ifdef CAVE_PWR
    const uint32_t z80_w = 0x180040, z80_n = 16384;
#else
    const uint32_t z80_w = 0x200040, z80_n = 8192;
#endif
    for (uint32_t w = z80_w; w < z80_w + z80_n; w++) {
        t->dl_wr = 1; t->dl_addr = w; t->dl_data = rom16(2 * w);
        half(0); half(1); cyc++;
    }
    t->dl_wr = 0;
#endif
#endif

    // power-on: reset held a while with the image in place
#ifdef ANALOGIZER
    uint32_t anz_word = 0;              // as the file holds it (little-endian)
    t->anz_cont1 = anz_cont1; t->anz_cont2 = anz_cont2;
    t->anz_bank0_in = 0xf; t->anz_pin31_in = 1;
    if (anz_file) {
        uint8_t b[4] = {0, 0, 0, 0};
        FILE* f = fopen(anz_file, "rb");
        if (!f) { perror(anz_file); return 1; }
        size_t n = fread(b, 1, 4, f);
        fclose(f);
        anz_word = b[0] | b[1] << 8 | b[2] << 16 | (uint32_t)b[3] << 24;
        t->anz_data = (uint32_t)b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3];
        t->anz_wr = 1;
        fprintf(stderr, "analogizer.bin: %zu bytes, word %08x\n", n, anz_word);
    }
#endif
    for (int i = 0; i < 64; i++) { half(0); half(1); cyc++; }
#ifdef ANALOGIZER
    t->anz_wr = 0;
#endif
    t->rom_loaded = 1;
    for (int i = 0; i < 64; i++) { half(0); half(1); cyc++; }
    t->rst = 0; t->rst_cpu = 0; t->rst_vid = 0; t->ss_rst = 0;

#ifdef APF_VIDEO
    ApfVideo av;
    av.wide = game == 4 || game == 6 || game == 7 || game == 8 || game == 10;
    av.high = game == 6 ? 224 : 240;
    av.top  = game == 6 ? 8 : 1;
    av.slot_on  = game == 6 ? 5 : 4;
    av.slot_off = game == 6 ? 2 : av.wide || rot_set == 1 ? 0 : rot_set == 2 ? 3 : 1;
    int av_reset = 0;
#endif

    // ------------------------------------------------------------- video
    std::vector<uint8_t> img(320 * 240 * 3, 0);
    int x = 0, y = 0, frame = 1;
    int prev_hb = 1, prev_vb = 1;
    FILE* stats = fopen((outdir + "/stats.csv").c_str(), "w");
    fprintf(stats, "frame,cycles,bus_cycles,max_wait,max_wait_addr,irqs,swaps,spr_bursts,fb_rd_bursts,fb_wr_beats,snd_max_clocks,snd_late,as_clk");
#ifdef POCKET_MEM
    fprintf(stats, ",draw_clk,fb_rd_wait,wait_prog,wait_snd,wait_l0,wait_l1,wait_l2,wait_spr0,wait_spr1");
#endif
    fprintf(stats, "\n");

    // ------------------------------------------------------------- sound
    // the board's true rate for the log's times; MAME's whole one in the WAV
    const double snd_rate = game == 6 ? 16000000.0 / 192.0 : 88200.0;
    std::vector<int16_t> wav;
    FILE* ymz_log = ymz_log_path ? fopen(ymz_log_path, "w") : nullptr;
    if (ymz_log) fprintf(ymz_log, "# the board, game %d\n", game);
    FILE* oki_log = oki_log_path ? fopen(oki_log_path, "w") : nullptr;
    if (oki_log) fprintf(oki_log, "# the board, game %d\n", game);
    long oki_begun = 0;                 // OKI 1's samples begun
    std::vector<int32_t> oki_out[2];
    long snd_started = 0;               // samples begun
    uint64_t snd_begin = 0, snd_max_f = 0, snd_late_f = 0, snd_late = 0;
    bool snd_busy_prev = false, ymz_wr_prev = false, ymz_rd_prev = false;
    bool ymz_read_pending = false; long ymz_read_at = 0; bool ymz_read_mid = false;
    uint8_t ymz_reg = 0;
    FILE* ymz_trace = ymz_trace_path ? fopen(ymz_trace_path, "w") : nullptr;
    std::deque<std::string> ymz_queued;      // the writes in the chip's queue, as traced
    uint64_t clk_cpu_n = 0;
    FILE* z80_log = z80_log_path ? fopen(z80_log_path, "w") : nullptr;
    if (z80_log) fprintf(z80_log, "# the board, game %d\n", game);
    uint64_t z80_base = 0;                  // the board's clock 0 (the 68000's, MAME's time 0)
    std::vector<int16_t> ym_out;

    // ------------------------------------------------------------- monitors
    FILE* trace = (trace_path && !save_path && !load_path) ? fopen(trace_path, "w") : nullptr;
    long traced = 0;
    bool as_prev = false, have_rec = false;
    uint32_t rec_a = 0, rec_d = 0, rec_m = 0; bool rec_rd = false, rec_iack = false;
    uint64_t as_start = 0, max_wait = 0; uint32_t max_wait_addr = 0; bool waiting = false;
    uint64_t bus_f = 0, irq_f = 0, swap_f = 0, sprb_f = 0, fbr_f = 0, fbw_f = 0;
    std::vector<uint64_t> as_hist(64, 0);       // AS held, clk_cpu clocks, by length
    uint64_t as_clk_f = 0;                      // AS held this frame, clk_cpu clocks
    bool swap_prev = false;
#ifdef POCKET_MEM
    uint16_t rows_w_prev = t->fb_rows_written, rows_r_prev = t->fb_rows_read;
    uint8_t rom_req_prev = 0;
    uint16_t rows_seen = rows_w_prev;
    uint64_t swap_at = 0, draw_end = 0, draw_max_f = 0, draw_max = 0;
    uint64_t req_at[8] = {0}, req_max_f[8] = {0}, req_max[8] = {0};
    std::vector<uint64_t> lat_hist(128, 0);     // the layers' line reads, by clocks
#endif
#ifdef ANALOGIZER
    std::vector<uint8_t> anz_buf, anz_prev;
    uint64_t anz_off_clocks = 0, anz_idle_bad = 0;
    int anz_idx = 0; bool anz_clk_prev = false;
    uint32_t anz_held[2] = {0, 0}, anz_held_db15 = 0;
    // each pad's buttons, in the order its shift register sends them
    static const char* snes_b[] = {"B", "Y", "Select", "Start", "Up", "Down", "Left", "Right", "A", "X", "L", "R"};
    static const char* nes_b[]  = {"A", "B", "Select", "Start", "Up", "Down", "Left", "Right"};
    // DB15: P1 D C B A Right Left Down Up, P2 Right Left Down Up, P1 F E
    // Select Start, P2 F E Select Start D C B A
    static const char* db15_b[] = {"D", "C", "B", "A", "Right", "Left", "Down", "Up"};
    static const int db15_p1[] = {0, 1, 2, 3, 4, 5, 6, 7, 13, 12, 14, 15};     // D C B A R L Dn Up E F Sel St
    static const int db15_p2[] = {20, 21, 22, 23, 8, 9, 10, 11, 17, 16, 18, 19};
    static const char* db15_n[] = {"D", "C", "B", "A", "Right", "Left", "Down", "Up", "E", "F", "Select", "Start"};
    (void)db15_b;
    const char** pad_names = anz_pad == "snes" ? snes_b : anz_pad == "nes" ? nes_b : db15_n;
    int pad_n = anz_pad == "snes" ? 12 : anz_pad == "nes" ? 8 : 12;
    FILE* anz_keys = anz_pad.empty() ? nullptr : fopen((outdir + "/anz_keys.csv").c_str(), "w");
    if (anz_keys) fprintf(anz_keys, "frame,pad1,pad2,key1,key2,p1_snac\n");
    auto anz_write = [&](int n) {
        if (!anz_raw) return;
        char fn[512];
        snprintf(fn, sizeof fn, "%s/anz_%05d.raw", outdir.c_str(), n);
        FILE* f = fopen(fn, "wb");
        fwrite(anz_prev.data(), 1, anz_prev.size(), f);
        fwrite(anz_buf.data(), 1, anz_buf.size(), f);
        fclose(f);
    };
#endif
    // --ss-measure: what the save states' clean point rests on, one line a
    // sprite draw in ssm.csv, for the interval from the draw before it
    FILE* ssm = ss_measure ? fopen((outdir + "/ssm.csv").c_str(), "w") : nullptr;
    if (ssm) fprintf(ssm, "frame,drawn_bank,wr_before_swap,swaps,swap_line,swap_vb,swap_clean,swap_clean_rtl,"
                          "pulses,bank_at_swap,wr_in_window,window_cpu,swap_from_vbl_cpu,draw_clk,clear_clk,"
                          "layer_req_clk,tile_rd_clk,first_wr_window_cpu,first_any_wr_window_cpu\n");
    struct {
        bool on = false;                  // a draw seen: an interval runs
        int bank = 0;                     // the bank that draw read
        long wr_before = 0, wr_window = 0;
        int swaps = 0, line = -1, vb = 0, clean = -1, clean_rtl = -1, pulses = 0, bank_sw = -1;
        uint64_t swap_cyc = 0, draw_cyc = 0, draw_len = 0, clr_start = 0, clr_len = 0;
        uint64_t vbl_cpu = 0;             // clk_cpu count at the last vblank rise
        long swap_from_vbl = -1;
        long layer_first = -1, tile_first = -1;
        long first_win = -1, first_any = -1; uint64_t swap_cpu = 0;
        uint64_t vb_rise = 0; bool vb_prev = true, clr_prev = false, idle_prev = true, wr_seen = false;
        bool sw_prev = false, drawing = false;
    } M;
    const uint32_t spr_base = (game == 7 || game == 8) ? 0xa00000 : (game == 2 || game == 9 || game == 10) ? 0x500000 : 0x400000;
    uint64_t cpu_n_all = 0;
    // ------------------------------------------------------- save states
#ifdef CAVE_PWR
    const int NW = 0x30000;       // the file, in words
#else
    const int NW = 0x28000;
#endif
    std::vector<uint16_t> sbuf(NW, 0);
    enum { W_IDLE, W_ASK, W_ASKWAIT, W_READ, W_GO, W_GOWAIT, W_WRITE, W_LGO, W_LWAIT, W_DONE } wst = W_IDLE;
    int wk = 0, wc = 0;
    bool reading_resave = false;
    // ---- --bridge: pocket_state, and the Pocket's side of it on clk_74a
    Vbridge* br = nullptr;
    if (bridge) {
        br = new Vbridge;
        br->clk_74a = 0; br->clk = 0; br->bridge_endian_little = 0; br->reset_n = 1;
        br->bridge_rd = 0; br->bridge_wr = 0; br->savestate_start = 0; br->savestate_load = 0;
        br->rom_loaded = 1;
        br->eval();
    }
    enum { P_IDLE, P_ACK, P_POLL, P_DELAY, P_READ, P_STALL, P_WRITE, P_LRESET, P_LACK, P_LPOLL, P_LATE, P_ABANDON, P_WAITGO, P_DONE } ps = P_IDLE;
    const long P_CHUNK = 4096, P_STALL_CLKS = 40000;
    long pa = 0, pt = 0, pchunk_end = 0, p_file_bytes = 0;
    bool pfirst = true, p_resave = false, p_reset_n = true, p_letgo_seen = false;
    double pphase = 0;
    std::vector<uint8_t> pfile;
    std::vector<uint16_t> pother;                // --bridge-before's file
    const std::vector<uint16_t>* psrc = &sbuf;   // the file going in
    size_t p_bi = 0;                             // how many of --bridge-before are done
    int p_again = 0, p_next = 0, p_from = 0;
    long p_since = -1, p_host = 0, p_late = -1;  // clk_cpu since a save's Savestate Start; left of Reset Game; since the vblank
    bool p_vb = false, p_rst_prev = false, p_save2 = false;
    // the window's words, timed (dbg_ss_word)
    unsigned w_words = 0, w_slow_bus = 0, w_slow_ee = 0, w_pend_last = 0, w_err_seen = 0;
    bool w_busy_prev = false, w_ee_word = false;
    bool reading_save2 = false;
    if (load_path) {
        FILE* f = fopen(load_path, "rb");
        if (!f) { perror(load_path); return 1; }
        std::vector<uint8_t> b(NW * 2, 0);
        size_t n = fread(b.data(), 1, b.size(), f);
        fclose(f);
        if (n != b.size()) fprintf(stderr, "state: %s is %zu bytes, not %d\n", load_path, n, NW * 2);
        for (int k = 0; k < NW; k++) sbuf[k] = (uint16_t)(b[2 * k] << 8 | b[2 * k + 1]);
    }
    int lg_saved = -1;            // the saving run's frame at its let-go
    if (load_path) {
        std::string tb = std::string(load_path) + ".tb";
        FILE* f = fopen(tb.c_str(), "r");
        if (f) { if (fscanf(f, "%d", &lg_saved) != 1) lg_saved = -1; fclose(f); }
    }
    // the press plan's frame offset; the loaded run's plan is off until it lets go
    int plan_offset = 0;
    bool plan_on = !load_path;
    auto apply_inputs = [&](int fr) {          // the inputs for frame fr, just begun
        if (presses.empty()) return;
        uint16_t in[8] = {0, 0, 0, 0, 0, 0, 0, 0};
        if (plan_on)
            for (auto& pr : presses)
                if (fr - 1 >= pr.from && fr - 1 <= pr.to) in[pr.port] |= 1u << pr.bit;
        t->p1 = in[0]; t->p2 = in[1]; t->coin = in[2]; t->start = in[3]; t->service = in[4];
#ifdef POCKET_MEM
        t->key1 = in[6]; t->key2 = in[7];
#endif
        if (replay < 0) t->pause = in[5];
    };
    auto crc_add = [](uint32_t c, const uint8_t* q, size_t n) {
        c = ~c;
        for (size_t i = 0; i < n; i++) {
            c ^= q[i];
            for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & (0u - (c & 1)));
        }
        return ~c;
    };
    FILE* after = nullptr;
    int after_k = 0;
    uint32_t snd_crc = 0, win_crc = 0;
    FILE* after_snd = nullptr; FILE* snd_chg = nullptr;
    unsigned long long win_n = 0; int win_k = 0, chg_prev = -1;
    if (snd_chg_path) snd_chg = fopen(snd_chg_path, "w");
    unsigned frz_line = 0, frz_voices = 0, frz_frame = 0;
    bool frz_prev = false, frz_dirty = false;
    auto write_state = [&](const char* path) {
        FILE* f = fopen(path, "wb");
        if (!f) { perror(path); exit(1); }
        for (int k = 0; k < NW; k++) { uint8_t b2[2] = { (uint8_t)(sbuf[k] >> 8), (uint8_t)sbuf[k] }; fwrite(b2, 1, 2, f); }
        fclose(f);
        unsigned pc = (unsigned)sbuf[0x62] << 16 | sbuf[0x63];
        unsigned n = (unsigned)(sbuf[0x20] & 15) << 16 | sbuf[0x21];
        fprintf(stderr, "state: %s: froze in frame %u, line %u, N %u, PC %06x%s, voices playing %d; "
                "bus words with no DTACK so far %u\n",
                path, frz_frame, frz_line, n, pc, sbuf[0x68] ? " (STOP)" : "",
                __builtin_popcount(frz_voices), (unsigned)t->ss_nodtack);
        if (frz_dirty)
            fprintf(stderr, "state: the bank on screen was written after its draw began: a loaded run's "
                    "first picture may differ\n");
    };
#ifndef POCKET_MEM
    // FX68K_DUMP: the 68000's internal latches at the let-go, to compare two runs
    auto fx_dump = [&](const char* tag) {
        if (!getenv("FX68K_DUMP")) return;
        fprintf(stderr, "fx68k %s:", tag);
        fprintf(stderr, " Ir=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__Ir);
        fprintf(stderr, " Irc=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__Irc);
        fprintf(stderr, " Ird=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__Ird);
        fprintf(stderr, " ftu=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__ftu);
        fprintf(stderr, " microAddr=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__microAddr);
        fprintf(stderr, " nanoAddr=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__nanoAddr);
        fprintf(stderr, " microLatch=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__microLatch);
        fprintf(stderr, " tState=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__tState);
        fprintf(stderr, " Tpend=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__Tpend);
        fprintf(stderr, " intPend=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__intPend);
        fprintf(stderr, " inl=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__inl);
        fprintf(stderr, " rIpl=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__rIpl);
        fprintf(stderr, " iIpl=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__iIpl);
        fprintf(stderr, " eCntr=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__eCntr);
        fprintf(stderr, " rVma=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__rVma);
        fprintf(stderr, " alue=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__alue);
        fprintf(stderr, " pswI=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__pswI);
        fprintf(stderr, " pswS=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__pswS);
        fprintf(stderr, " pswT=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__pswT);
        fprintf(stderr, " A0Err=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__A0Err);
        fprintf(stderr, " excRst=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excRst);
        fprintf(stderr, " Dbl=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__Dbl);
        fprintf(stderr, " Dbh=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__Dbh);
        fprintf(stderr, " Abl=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__Abl);
        fprintf(stderr, " Abh=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__Abh);
        fprintf(stderr, " Dbd=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__Dbd);
        fprintf(stderr, " Abd=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__Abd);
        fprintf(stderr, " Atl=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__Atl);
        fprintf(stderr, " Ath=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__Ath);
        fprintf(stderr, " auReg=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__auReg);
        fprintf(stderr, " aob=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__aob);
        fprintf(stderr, " dbin=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__dbin);
        fprintf(stderr, " PcH=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__PcH);
        fprintf(stderr, " PcL=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__PcL);
        fprintf(stderr, " prenLatch=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__prenLatch);
        fprintf(stderr, " preDbl=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__preDbl);
        fprintf(stderr, " preDbh=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__preDbh);
        fprintf(stderr, " preAbl=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__preAbl);
        fprintf(stderr, " preAbh=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__preAbh);
        fprintf(stderr, " preAbd=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__preAbd);
        fprintf(stderr, " preDbd=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__preDbd);
        fprintf(stderr, " aOperand=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__alu__DOT__aOperand);
        fprintf(stderr, " dOperand=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__alu__DOT__dOperand);
        fprintf(stderr, " aluLatch=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__alu__DOT__aluLatch);
        fprintf(stderr, " result=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__alu__DOT__result);
        fprintf(stderr, " pswCcr=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__alu__DOT__pswCcr);
        fprintf(stderr, " oper=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__alu__DOT__oper);
        fprintf(stderr, " bcdLatch=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__alu__DOT__bcdLatch);
        fprintf(stderr, " ccrCore=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__alu__DOT__ccrCore);
        fprintf(stderr, " dob=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__dataIo__DOT__dob);
        fprintf(stderr, " movemRx=%llx", (unsigned long long)t->rootp->cave68000_sim__DOT__dut__DOT__main__DOT__cpu__DOT__cpu__DOT__excUnit__DOT__movemRx);
        fprintf(stderr, "\n");
    };
#else
    auto fx_dump = [&](const char*) {};
#endif
    auto let_go = [&]() {
        fx_dump("let-go");
        std::string ap = outdir + "/after.txt";
        after = fopen(ap.c_str(), "w");
        after_k = 0; snd_crc = 0;
        after_snd = fopen((outdir + "/sound.txt").c_str(), "w");
        win_crc = 0; win_n = 0; win_k = 0;
        if (after_frames > 0) frames = frame + after_frames;
        fprintf(stderr, "state: let go at frame %d, clock %llu\n", frame, (unsigned long long)cyc);
        if (trace_path && !trace) trace = fopen(trace_path, "w");
        if (save_path && !load_path) {
            std::string tb = std::string(save_path) + ".tb";
            FILE* f = fopen(tb.c_str(), "w");
            fprintf(f, "%d\n", frame);
            fclose(f);
        }
        if (load_path) {
            plan_on = true;
            if (lg_saved >= 0) plan_offset = lg_saved - frame;
            apply_inputs(frame + plan_offset);
        }
        wst = W_DONE;
    };
    // ---- --bridge: the Pocket's side, a clk_cpu clock at a time. The board's
    // window as it stood before this edge (captured in the falling half) goes
    // into pocket_state, its clk_74a runs the clocks that fall in this
    // period, then its clk_cpu edge; what it drives goes to the board for the
    // next edge. The board's reset and pause as core_top makes them.
    struct { unsigned status = 0, loading = 0, refused = 0, d = 0; } bw;
    bool br_abort_seen = false;
    auto p_clock = [&]() {
        br->bridge_rd = 0; br->bridge_wr = 0;
        switch (ps) {
        case P_IDLE:
            if (save_path && !load_path && frame >= save_frame) {
                br->savestate_start = 1; ps = P_ACK; p_resave = false;
                fprintf(stderr, "state: Savestate Start at frame %d\n", frame);
                p_since = 0;
            } else if (load_path && frame >= std::max(load_frame, p_next)) {
                pa = 0; pt = 0; pchunk_end = P_CHUNK;
                p_file_bytes = br_short >= 0 ? std::min<long>(br_short & ~3L, NW * 2) : NW * 2;
                psrc = &sbuf; p_again = 0;
                if (p_bi < br_before.size()) {
                    const std::string& b = br_before[p_bi];
                    p_file_bytes = NW * 2;
                    if (b == "twice") p_again = 1;
                    else if (!b.compare(0, 6, "short:")) p_file_bytes = std::min<long>(atol(b.c_str() + 6) & ~3L, NW * 2);
                    else if (b != "abandon") {
                        FILE* f = fopen(b.c_str(), "rb");
                        if (!f) { perror(b.c_str()); exit(1); }
                        std::vector<uint8_t> v(NW * 2, 0);
                        if (fread(v.data(), 1, v.size(), f) == 0) { fprintf(stderr, "state: %s is empty\n", b.c_str()); exit(1); }
                        fclose(f);
                        pother.resize(NW);
                        for (int k = 0; k < NW; k++) pother[k] = (uint16_t)(v[2 * k] << 8 | v[2 * k + 1]);
                        psrc = &pother;
                    }
                    fprintf(stderr, "state: first, %s:\n", b.c_str());
                }
                if (br_reset) { p_reset_n = false; br->reset_n = 0; }
                fprintf(stderr, "state: the file's %ld bytes going in at frame %d%s\n", p_file_bytes, frame,
                        br_reset ? ", the Pocket's reset held" : "");
                ps = P_WRITE;
            }
            break;
        case P_DONE:
            if (save2_path && save2_k >= 0 && after && after_k >= save2_k) {
                br->savestate_start = 1; ps = P_ACK; p_resave = false; p_save2 = true; p_since = 0; save2_k = -1;
                fprintf(stderr, "state: Savestate Start again at frame %d\n", frame);
            }
            break;
        case P_ACK:
            if (br->savestate_start_ack) { br->savestate_start = 0; ps = P_POLL; }
            break;
        case P_POLL:
            if (br->savestate_start_err) {
                fprintf(stderr, "state: Savestate Start answered an error at frame %d; the game goes on\n", frame);
                plan_on = true; wst = W_DONE; ps = P_DONE; break;
            }
            if (br->savestate_start_ok) {
                pfile.assign(NW * 2, 0); pa = 0; pt = 0; pfirst = true; pchunk_end = P_CHUNK;
                ps = P_DELAY;
            }
            break;
        case P_DELAY:
            if (++pt == 20000) { pt = 0; ps = P_READ; }
            break;
        case P_READ:
            // a pair: its address, the bus's value a few clocks on (what the
            // read before fetched), then this read's strobe
            if (pt == 0) br->bridge_addr = 0x40000000 + pa;
            if (pt == 4 && !pfirst) {
                uint32_t d = br->bridge_rd_data; long o = pa - 4;
                pfile[o] = d >> 24; pfile[o + 1] = d >> 16; pfile[o + 2] = d >> 8; pfile[o + 3] = d;
            }
            if (pt == 5) br->bridge_rd = 1;
            if (++pt == br_period) {
                pt = 0; pfirst = false;
                if (pa >= NW * 2) {
                    for (int k = 0; k < NW; k++) sbuf[k] = (uint16_t)(pfile[2 * k] << 8 | pfile[2 * k + 1]);
                    write_state(p_save2 ? save2_path : p_resave ? resave_path : save_path);
                    ps = P_WAITGO;
                }
                else if (pa == pchunk_end) { ps = P_STALL; pt = 0; }
                else pa += 4;
            }
            break;
        case P_STALL:
            // a chunk gone to the card: the next starts with the pair just read, again
            if (++pt >= P_STALL_CLKS) { pt = 0; pfirst = true; pchunk_end += P_CHUNK; ps = P_READ; }
            break;
        case P_WRITE:
            if (pt == 0) {
                br->bridge_addr = 0x40000000 + pa;
                br->bridge_wr_data = (uint32_t)((*psrc)[pa / 2] << 16 | (*psrc)[pa / 2 + 1]);
            }
            if (pt == 5) br->bridge_wr = 1;
            if (++pt == br_period) {
                pt = 0; pa += 4;
                if (pa >= p_file_bytes && p_again) { p_again--; pa = 0; pt = -P_STALL_CLKS; pchunk_end = P_CHUNK; }
                else if (pa >= p_file_bytes && p_bi < br_before.size() && br_before[p_bi] == "abandon") {
                    p_from = frame; ps = P_ABANDON;
                }
                else if (pa >= p_file_bytes) { ps = br_reset ? P_LRESET : P_LACK; br->savestate_load = br_reset ? 0 : 1; }
                else if (pa == pchunk_end) { pchunk_end += P_CHUNK; pt = -P_STALL_CLKS; }
            }
            break;
        case P_LRESET:
            // the Pocket's reset let go before Savestate Load
            if (++pt == 2000) { p_reset_n = true; br->reset_n = 1; }
            if (pt == 4000) { pt = 0; br->savestate_load = 1; ps = P_LACK; }
            break;
        case P_LACK:
            if (br->savestate_load_ack) { br->savestate_load = 0; ps = P_LPOLL; }
            break;
        case P_LPOLL:
            if (br->savestate_load_err && p_bi < br_before.size()) {
                fprintf(stderr, "state: answered an error at frame %d%s\n", frame, t->ss_refused ? " (the header refused)" : "");
                p_bi++; p_next = frame + br_gap; ps = P_IDLE;
            }
            else if (br->savestate_load_ok && p_bi < br_before.size()) {
                fprintf(stderr, "state: answered ok at frame %d: it must not\n", frame); exit(1);
            }
            else if (br->savestate_load_err) {
                if (!br_before.empty()) frames = std::min(frames, frame + 30);
                fprintf(stderr, "state: Savestate Load answered an error at frame %d%s; the game goes on\n", frame,
                        t->ss_refused ? " (the header refused)" : "");
                plan_on = true; wst = W_DONE; ps = P_DONE;
            }
            else if (br->savestate_load_ok) {
                if (resave_path && br_late >= 0) { ps = P_LATE; p_late = -1; }
                else if (resave_path) { br->savestate_start = 1; ps = P_ACK; p_resave = true; }
                else ps = P_WAITGO;
            }
            break;
        case P_LATE:
            if (p_late >= br_late) {
                br->savestate_start = 1; ps = P_ACK; p_resave = true; p_from = frame;
                fprintf(stderr, "state: Savestate Start %ld clocks after the vblank, the board's status %d\n", p_late, (int)t->ss_status);
            }
            break;
        case P_ABANDON:
            // no Savestate Load: the game has to start again by itself
            if (br_abort_seen || frame > p_from + 400) {
                fprintf(stderr, "state: given up at frame %d, %s\n", frame, br_abort_seen ? "the game started again" : "the board still stopped");
                p_bi++; p_next = frame + br_gap; ps = P_IDLE;
            }
            break;
        default: break;
        }
        if ((ps == P_ACK || ps == P_POLL) && p_resave && br_late >= 0 && frame > p_from + 200) {
            fprintf(stderr, "state: Savestate Start not answered in 200 frames\n"); exit(1);
        }
        br->clk_74a = 1; br->eval();
        br->clk_74a = 0; br->eval();
    };
    auto p_step = [&]() {
        if (p_since >= 0 && p_since++ == br_reset_in) {
            p_host = 32000;
            fprintf(stderr, "state: Reset Game at frame %d, line %d%s\n", frame, (int)t->dbg_vpos, t->dbg_freeze ? ", frozen" : "");
        }
        if (p_host > 0) p_host--;
        if (ps == P_LATE) { if (p_late >= 0) p_late++; else if (t->vblank && !p_vb) p_late = 0; }
        p_vb = t->vblank;
        for (pphase += 74.25 / 32.0; pphase >= 1; pphase -= 1) p_clock();
        br->ss_status = bw.status; br->ss_loading = bw.loading; br->ss_do = bw.d;
        br->host_rst = p_host > 0;
        br->clk = 1; br->eval();
        br->clk = 0; br->eval();
        t->ss_save = br->ss_save; t->ss_go = br->ss_go; t->ss_addr = br->ss_addr;
        t->ss_rd = br->ss_rd; t->ss_wr = br->ss_wr; t->ss_di = br->ss_di;
        bool rst = br->game_rst;
        t->rst = rst; t->rst_cpu = rst; t->rst_vid = rst; t->ss_rst = br->abort_rst;
        if (rst != p_rst_prev) fprintf(stderr, "state: the board %s reset at frame %d, clock %llu\n", rst ? "in" : "out of", frame, (unsigned long long)cyc);
        p_rst_prev = rst;
        if (br->abort_rst && !br_abort_seen)
            fprintf(stderr, "state: the load cut short at frame %d: the board and its engine reset\n", frame);
        br_abort_seen = br->abort_rst;
        if (br_menu)
            t->pause = (save_path && !load_path && frame >= save_frame - 5 && !p_letgo_seen) && !br->pause_lift;
    };
    int loaded_frame = -1;       // --replay: the frame the loader finished in
    bool replay_done = false;

    while (frame <= frames && !replay_done) {
        // ---- the falling half: the board settles on this period's inputs
        half(0);

#ifndef POCKET_MEM
        // ---- requests taken at the coming edge
        {
            bool rd[6] = { (bool)t->prog_rd, (bool)t->snd_rd,
                           (bool)(t->tile_rd & 1), (bool)(t->tile_rd & 2), (bool)(t->tile_rd & 4), (bool)(t->tile_rd & 8) };
            uint32_t ad[6] = { t->prog_addr, t->snd_addr, t->tile_addr[0], t->tile_addr[1], t->tile_addr[2],
                               t->tile_addr[3] };
            for (int p = 0; p < 6; p++)
                if (rd[p] && !lp[p].busy) { lp[p].busy = true; lp[p].cnt = rom_lat; lp[p].addr = ad[p] & ~7u; lp[p].beat = 0; }
        }
        if (t->spr_rd && t->spr_wait_n) {
            spr.busy = true; spr.cnt = spr_lat; spr.addr = t->spr_addr; spr.len = t->spr_len; spr.beat = 0;
            sprb_f++;
        }
        if (t->fbr_rd && t->fbr_wait_n) {
            fbr.busy = true; fbr.cnt = fb_lat; fbr.addr = t->fbr_addr; fbr.len = 16; fbr.beat = 0;
            fbr_f++;
        }
        if (t->fb_wr && t->fb_wait_n) {
            if (t->fb_beat == 0) fbw_base = t->fb_addr;
            uint32_t w = ((fbw_base >> 3) + t->fb_beat) & ((1u << 18) - 1);
            uint64_t v = fbmem[w], d = t->fb_din;
            for (int k = 0; k < 8; k++)
                if ((t->fb_mask >> k) & 1) {
                    uint64_t m = 0xffull << (8 * k);
                    v = (v & ~m) | (d & m);
                }
            fbmem[w] = v;
            fbw_f++;
        }
        if ((t->ee_rd || t->ee_wr) && !eep.busy) {
            uint32_t a = (t->ee_addr >> 1) & 63;
            if (t->ee_wr) ee[a] = t->ee_din;
            eep.busy = true; eep.rd = t->ee_rd; eep.a = a;
        }

#endif
        // ---- the rising half
        bw.status = t->ss_status; bw.loading = t->ss_loading; bw.refused = t->ss_refused; bw.d = t->ss_do;
        half(1);
        cyc++;

#ifndef POCKET_MEM
        // ---- the memories answer for the next period
        {
            uint16_t dout[6] = {0}; bool valid[6] = {false};
            for (int p = 0; p < 6; p++) {
                LinePort& P = lp[p];
                if (!P.busy) continue;
                if (P.cnt > 0) { P.cnt--; continue; }
                dout[p] = rom16(P.addr + 2 * P.beat); valid[p] = true;
                if (++P.beat == 4) P.busy = false;
            }
            t->prog_valid = valid[0]; t->prog_dout = dout[0]; t->prog_wait_n = !lp[0].busy;
            t->snd_valid  = valid[1]; t->snd_dout  = dout[1]; t->snd_wait_n  = !lp[1].busy;
            t->tile_valid = valid[2] | valid[3] << 1 | valid[4] << 2 | valid[5] << 3;
            t->tile_dout  = (uint64_t)dout[2] | (uint64_t)dout[3] << 16 | (uint64_t)dout[4] << 32 |
                            (uint64_t)dout[5] << 48;
            t->tile_wait_n = !lp[2].busy | !lp[3].busy << 1 | !lp[4].busy << 2 | !lp[5].busy << 3;
        }
        t->spr_valid = 0;
        if (spr.busy) {
            if (spr.cnt > 0) spr.cnt--;
            else {
                t->spr_dout = rom64(spr.addr + 8 * spr.beat); t->spr_valid = 1;
                if (++spr.beat == spr.len) spr.busy = false;
            }
        }
        t->spr_wait_n = !spr.busy;
        t->fbr_valid = 0;
        if (fbr.busy) {
            if (fbr.cnt > 0) fbr.cnt--;
            else {
                t->fbr_dout = fbmem[((fbr.addr >> 3) + fbr.beat) & ((1u << 18) - 1)]; t->fbr_valid = 1;
                if (++fbr.beat == fbr.len) fbr.busy = false;
            }
        }
        t->fbr_wait_n = !fbr.busy;
        t->fb_wait_n = 1;
        t->ee_valid = 0;
        if (eep.busy) {
            if (eep.rd) { t->ee_dout = ee[eep.a]; t->ee_valid = 1; }
            eep.busy = false;
        }
        t->ee_wait_n = !eep.busy;

#else
        {
            uint8_t rq = t->dbg_rom_req;
            uint8_t rise = rq & ~rom_req_prev, fall = ~rq & rom_req_prev;
            for (int p = 0; p < 8; p++) {
                if ((rise >> p) & 1) req_at[p] = cyc;
                if ((fall >> p) & 1) {
                    req_max_f[p] = std::max(req_max_f[p], cyc - req_at[p]);
                    if ((p >= 2 && p <= 4) || p == 7) lat_hist[std::min<uint64_t>(127, cyc - req_at[p])]++;
                }
            }
            sprb_f += ((rise >> 5) & 1) + ((rise >> 6) & 1);
            rom_req_prev = rq;
            // the drawing time: from a swap to the last row written after it
            if (t->fb_rows_written != rows_seen) { rows_seen = t->fb_rows_written; draw_end = cyc; }
        }
#endif
        // ---- save-state measurements: on clk, then at each clk_cpu edge (and,
        // for a save, whether the bank on screen was written after its draw began)
        if (ssm || save_path) {
            bool vb = t->vblank;
            if (vb && !M.vb_prev) { M.vb_rise = cyc; M.layer_first = M.tile_first = -1; }
            M.vb_prev = vb;
            if (vb && M.layer_first < 0 && t->dbg_layer_req) M.layer_first = (long)(cyc - M.vb_rise);
            if (vb && M.tile_first < 0 && t->dbg_tile_rd) M.tile_first = (long)(cyc - M.vb_rise);
            bool clr = t->dbg_fb_clear_busy;
            if (clr && !M.clr_prev) M.clr_start = cyc;
            if (!clr && M.clr_prev) M.clr_len = cyc - M.clr_start;
            M.clr_prev = clr;
            bool idle = t->dbg_gpu_idle;
            if (M.drawing && idle && !M.idle_prev) { M.draw_len = cyc - M.draw_cyc; M.drawing = false; }
            M.idle_prev = idle;
            if (t->dbg_draw_start) {
                if (M.on && ssm) {
                    fprintf(ssm, "%d,%d,%ld,%d,%d,%d,%d,%d,%d,%d,%ld,%llu,%ld,%llu,%llu,%ld,%ld,%ld,%ld\n", frame, M.bank,
                            M.wr_before, M.swaps, M.line, M.vb, M.clean, M.clean_rtl, M.pulses, M.bank_sw,
                            M.wr_window, M.swaps ? (unsigned long long)((cyc - M.swap_cyc) / 3) : 0ull,
                            M.swap_from_vbl, (unsigned long long)M.draw_len, (unsigned long long)M.clr_len,
                            M.layer_first, M.tile_first, M.first_win, M.first_any);
                    fflush(ssm);
                }
                M.on = true; M.bank = t->dbg_spr_bank; M.wr_before = M.wr_window = 0;
                M.swaps = 0; M.line = -1; M.vb = 0; M.clean = M.clean_rtl = -1; M.pulses = 0; M.bank_sw = -1;
                M.swap_from_vbl = -1; M.draw_len = 0; M.clr_len = 0; M.first_win = M.first_any = -1;
                M.draw_cyc = cyc; M.drawing = true;
            }
            if (cpu_rose) {
                cpu_n_all++;
                if (t->dbg_vbl_rise_cpu) M.vbl_cpu = cpu_n_all;
                bool sw = t->dbg_sprite_swap;
                if (sw && !M.sw_prev) {
                    if (M.swaps++ == 0) {
                        M.swap_cyc = cyc; M.line = t->dbg_vpos; M.vb = t->vblank;
                        M.clean = t->dbg_gpu_idle && t->dbg_fb_writes_idle;
                        M.pulses = t->dbg_pulses; M.bank_sw = t->dbg_spr_bank;
                        M.swap_from_vbl = (long)(cpu_n_all - M.vbl_cpu); M.swap_cpu = cpu_n_all;
                    }
                } else if (M.swaps == 1 && M.clean_rtl < 0 && !sw && M.sw_prev)
                    M.clean_rtl = t->dbg_swap_clean;
                M.sw_prev = sw;
                bool as = t->dbg_as;
                if (!as) M.wr_seen = false;
                else if (!M.wr_seen && t->dbg_dtack && !t->dbg_rw) {
                    M.wr_seen = true;
                    uint32_t a = t->dbg_addr;
                    bool spr = M.on && a >= spr_base && a < spr_base + 0x10000;
                    if (spr && M.swaps && M.first_any < 0) M.first_any = (long)(cpu_n_all - M.swap_cpu);
                    if (spr && (int)((a - spr_base) >> 14) == M.bank) {
                        if (M.swaps && M.first_win < 0) M.first_win = (long)(cpu_n_all - M.swap_cpu);
                        (M.swaps ? M.wr_window : M.wr_before)++;
                    }
                }
            }
        }

        // ---- the state window, a clk_cpu clock at a time (inputs for the next edge)
        if (cpu_rose) {
            if (after) { uint16_t sv = t->snd; uint8_t b2[2] = { (uint8_t)sv, (uint8_t)(sv >> 8) }; snd_crc = crc_add(snd_crc, b2, 2);
                win_crc = crc_add(win_crc, b2, 2);
                if (snd_chg && chg_prev != sv) { fprintf(snd_chg, "%llu %04x\n", win_n, sv); chg_prev = sv; }
                if (++win_n % 557056 == 0) { fprintf(after_snd, "%d %08x\n", win_k++, win_crc); fflush(after_snd); win_crc = 0; } }
            bool fz = t->dbg_freeze;
            if (fz && !frz_prev && (br ? (ps == P_ACK || ps == P_POLL) : wst == W_ASKWAIT)) {
                frz_line = t->dbg_vpos; frz_voices = t->dbg_voices; frz_frame = frame;
                frz_dirty = M.wr_before + M.wr_window > 0;
                if (p_since >= 0) fprintf(stderr, "state: frozen %ld clocks after Savestate Start\n", p_since);
            }
            frz_prev = fz;
            // the window's words, as the engine times them
            {
                uint8_t w = t->dbg_ss_word;
                bool busy = w & 0x80, pend = w & 0x40, ee = w & 0x20;
                unsigned ec = w & 0x1f;
                if (busy && !w_busy_prev) { w_pend_last = 0; w_ee_word = false; w_words++; }
                if (busy && pend) { w_pend_last = ec + 1; w_ee_word |= ee; }
                if (!busy && w_busy_prev) {
                    if (w_ee_word) w_slow_ee = std::max(w_slow_ee, w_pend_last);
                    else w_slow_bus = std::max(w_slow_bus, w_pend_last);
                }
                w_busy_prev = busy;
                if (t->ss_status == 3 && (ps == P_READ || ps == P_WRITE || ps == P_STALL || ps == P_WAITGO)) w_err_seen++;
            }
            if (br) {
                p_step();
                if (ps == P_WAITGO && t->ss_status == 0 && !p_letgo_seen) { p_letgo_seen = true; let_go(); ps = P_DONE; }
                if (p_save2 && ps == P_WAITGO && t->ss_status == 0) { fprintf(stderr, "state: going on at frame %d\n", frame); ps = P_DONE; }
            }
            if (!br) t->ss_save = 0, t->ss_go = 0, t->ss_rd = 0, t->ss_wr = 0;
            if (!br) switch (wst) {
            case W_IDLE:
                if (save_path && frame >= save_frame) { wst = W_ASK; reading_resave = false; }
                else if (load_path && frame >= load_frame) { wst = W_WRITE; wk = 0; wc = 0; }
                break;
            case W_ASK:
                t->ss_save = 1; wc = 0; wst = W_ASKWAIT; break;
            case W_ASKWAIT:
                if (++wc < 12) break;
                if (t->ss_status == 3) {
                    // as the Pocket would see it: an error, and the game runs on
                    fprintf(stderr, "state: the save found no point (error) at frame %d; the game goes on\n", frame);
                    if (save2_path && reading_save2) return 1;
                    plan_on = true; wst = W_DONE; break;
                }
                if (t->ss_status == 2) { wst = W_READ; wk = 0; wc = 0; }
                break;
            case W_READ:
                if (wc == 0) {
                    if (wk > 0) sbuf[wk - 1] = t->ss_do;
                    if (wk == NW) {
                        write_state(reading_save2 ? save2_path : reading_resave ? resave_path : save_path);
                        if (t->ss_status == 3) { fprintf(stderr, "state: error while reading\n"); return 1; }
                        wst = W_GO; break;
                    }
                    t->ss_addr = wk; t->ss_rd = 1;
                }
                if (++wc == 16) { wc = 0; wk++; }
                break;
            case W_GO:
                t->ss_go = 1; wc = 0; wst = W_GOWAIT; break;
            case W_GOWAIT:
                if (++wc < 4) break;
                if (t->ss_status == 3) { fprintf(stderr, "state: error at the let-go\n"); return 1; }
                if (t->ss_status == 0) {
                    if (reading_save2) { reading_save2 = false; wst = W_DONE; fprintf(stderr, "state: let go after the second save at frame %d\n", frame); }
                    else let_go();
                }
                break;
            case W_WRITE:
                if (wc == 0) {
                    if (wk == 20 && !t->ss_loading) {
                        fprintf(stderr, "state: %s refused%s; the game goes on\n", load_path, t->ss_refused ? " (header)" : "");
                        plan_on = true; wst = W_DONE; break;
                    }
                    if (wk == NW) { wst = W_LGO; wc = 0; break; }
                    t->ss_addr = wk; t->ss_di = sbuf[wk]; t->ss_wr = 1;
                }
                if (++wc == 16) { wc = 0; wk++; }
                break;
            case W_LGO:
                // TRACE_LOAD: the load's own bus (the 68000's restore) traced too
                if (getenv("TRACE_LOAD") && trace_path && !trace) trace = fopen(trace_path, "w");
                if (++wc < 20) break;
                if (t->ss_status == 3) { fprintf(stderr, "state: error while loading\n"); return 1; }
                t->ss_go = 1; wc = 0; wst = W_LWAIT; break;
            case W_LWAIT:
                if (++wc < 4) break;
                if (t->ss_status == 3) { fprintf(stderr, "state: the load failed (error)\n"); return 1; }
                if (resave_path && t->ss_status == 2 && !reading_resave) {
                    reading_resave = true; wst = W_ASK; break;
                }
                if (t->ss_status == 0) let_go();
                break;
            case W_DONE:
                if (save2_path && after && after_k >= save2_k && !reading_save2 && save2_k >= 0) {
                    reading_save2 = true; save2_k = -1; wst = W_ASK;
                }
                break;
            default: break;
            }
        }

#ifdef POCKET_MEM
        // ---- the board's input words, at each clk_cpu edge (--inputs-log)
        if (in_log && cpu_rose && (t->dbg_p1 != in_p1_prev || t->dbg_p2 != in_p2_prev)) {
            in_p1_prev = t->dbg_p1; in_p2_prev = t->dbg_p2;
            fprintf(in_log, "%d,%d,%02x,%02x\n", frame, (int)t->dbg_vpos, in_p1_prev, in_p2_prev);
        }
#endif
        // ---- the 68000's bus, at each clk_cpu edge
        if (cpu_rose) {
            bool as = t->dbg_as;
            if (as && !as_prev) { as_start = cyc; waiting = true; bus_f++; if (t->dbg_fc == 7) irq_f++; }
            if (replay >= 0 && loaded_frame < 0 && as && t->dbg_rw && t->dbg_addr == 0x000500) {
                loaded_frame = frame;
                t->pause = 1;
                fprintf(stderr, "loaded in frame %d\n", frame);
            }
            if (as && t->dbg_dtack) {
                if (waiting) {
                    uint64_t w = cyc - as_start;
                    if (w > max_wait) { max_wait = w; max_wait_addr = t->dbg_addr; }
                    waiting = false;
                }
                rec_a = t->dbg_addr; rec_rd = t->dbg_rw;
                rec_m = (t->dbg_uds ? 0xff00 : 0) | (t->dbg_lds ? 0x00ff : 0);
                rec_d = (rec_rd ? t->dbg_din : t->dbg_dout) & rec_m;
                rec_iack = t->dbg_fc == 7;
                have_rec = true;
            }
            if (!as && as_prev) {
                as_hist[std::min<uint64_t>((cyc - as_start) / 3, 63)]++;
                as_clk_f += (cyc - as_start) / 3;
            }
            if (!as && as_prev && have_rec) {
                // (a command is logged on its strobe's clock, below)
                if (z80_log && (game == 7 || game == 8 ? rec_rd && rec_a == 0xd80000 :
                                rec_a >= 0xb8006c && rec_a <= 0xb8006f && !(!rec_rd && rec_a == 0xb8006e)))
                    fprintf(z80_log, "%.12f C %c %06x %04x\n", (double)(clk_cpu_n + 1 - z80_base) / 32e6,
                            rec_rd ? 'R' : 'W', rec_a, rec_d);
                if (trace && !rec_iack && !(trace_data_only && rec_a >= 0x400 && rec_a < (game == 7 || game == 8 ? 0x200000u : 0x100000u))) {
                    fprintf(trace, "%06x %c %04x %04x\n", rec_a, rec_rd ? 'R' : 'W', rec_d, rec_m);
                    if (++traced >= trace_count && trace_count > 0) { fclose(trace); trace = nullptr; }
                }
                have_rec = false;
            }
            as_prev = as;
            bool sw = t->dbg_sprite_swap;
            if (sw && !swap_prev) swap_f++;
#ifdef POCKET_MEM
            if (sw && !swap_prev) {
                if (swap_at && draw_end > swap_at) draw_max_f = std::max(draw_max_f, draw_end - swap_at);
                swap_at = cyc;
            }
#endif
            swap_prev = sw;

            // the sound: a sample out and the next begun at each snd_sample
            clk_cpu_n++;
            if (ymz_read_pending) {      // the status a read latched, the clock after
                if (ymz_log)
                    fprintf(ymz_log, "%.12f S %02x%s\n", (ymz_read_at + 0.5) / snd_rate, t->dbg_ymz_dout,
                            ymz_read_mid ? " +" : "");
                ymz_read_pending = false;
            }
            if (t->snd_sample) {
                if (snd_started > 0) wav.push_back((int16_t)t->snd);
                snd_started++;
                snd_begin = cyc;
            }
            if (t->snd_overrun) { snd_late_f++; snd_late++; }
            bool sb = t->dbg_ymz_busy;
            if (snd_busy_prev && !sb) snd_max_f = std::max<uint64_t>(snd_max_f, (cyc - snd_begin) / 3);
            snd_busy_prev = sb;
            if (ymz_log || ymz_trace) {
                // an access on the clock a sample begins comes after it
                bool on_begin = t->dbg_ymz_begin;
                bool mid = sb || on_begin;
                long lands = snd_started + on_begin;
                uint64_t since = (cyc - snd_begin) / 3;
                if (ymz_trace && t->dbg_ymz_apply && !ymz_queued.empty()) {
                    fprintf(ymz_trace, "%s applied %llu\n", ymz_queued.front().c_str(),
                            (unsigned long long)clk_cpu_n);
                    ymz_queued.pop_front();
                }
                if (t->dbg_ymz_wr && !ymz_wr_prev) {
                    if (!t->dbg_ymz_a0) ymz_reg = t->dbg_ymz_din;
                    else {
                        if (ymz_log)
                            fprintf(ymz_log, "%.12f W %02x %02x%s\n", (lands + 0.5) / snd_rate, ymz_reg,
                                    t->dbg_ymz_din, mid ? " +" : "");
                        if (ymz_trace) {
                            char b[96];
                            snprintf(b, sizeof b, "%llu %ld %llu W %02x %02x%s%s", (unsigned long long)clk_cpu_n,
                                     lands, (unsigned long long)since, ymz_reg, t->dbg_ymz_din,
                                     mid ? " +" : "", on_begin ? " b" : "");
                            ymz_queued.push_back(b);
                        }
                    }
                }
                if (t->dbg_ymz_rd && !ymz_rd_prev && t->dbg_ymz_a0) {
                    ymz_read_pending = true; ymz_read_at = lands; ymz_read_mid = mid;
                    if (ymz_trace)
                        fprintf(ymz_trace, "%llu %ld %llu S%s%s\n", (unsigned long long)clk_cpu_n, lands,
                                (unsigned long long)since, mid ? " +" : "", on_begin ? " b" : "");
                }
            }
            ymz_wr_prev = t->dbg_ymz_wr;
            ymz_rd_prev = t->dbg_ymz_rd;

            // DonPachi's OKIs: an access on the clock a sample begins lands after it
            {
                long lands = oki_begun + (t->dbg_oki_tick ? 1 : 0);
                double at = (lands + 0.5) / 15984.0;
                if (oki_log) {
                    if (t->dbg_oki_wr0) fprintf(oki_log, "%.12f W 0 %02x\n", at, t->dbg_oki_din);
                    if (t->dbg_oki_wr1) fprintf(oki_log, "%.12f W 1 %02x\n", at, t->dbg_oki_din);
                    if (t->dbg_nmk_wr) fprintf(oki_log, "%.12f N %d %02x\n", at, t->dbg_nmk_addr, t->dbg_oki_din);
                }
                if (t->dbg_oki_tick) oki_begun++;
                auto s20 = [](uint32_t v) { return (int32_t)(v << 12) >> 12; };
                if (t->dbg_oki_sv0) oki_out[0].push_back(s20(t->dbg_oki_s0));
                if (t->dbg_oki_sv1) oki_out[1].push_back(s20(t->dbg_oki_s1));
            }

            // the Z80 sound board: this edge is clk_cpu_n (from 1); one with
            // the board still in reset after it puts the board's clock 0
            // (MAME's time 0, the 68000's) two edges on. Its own accesses
            // carry the sound board's clock, which is MAME's time there.
            if (t->dbg_z80_reset) z80_base = clk_cpu_n + 2;
            // the command strobe after this edge is taken at the next: the
            // write's time on the board's clock, as MAME's C W line has it
            if (t->dbg_z80_cmd && z80_log)
                fprintf(z80_log, "%.12f C W %s %04x\n", (double)(clk_cpu_n + 1 - z80_base) / 32e6,
                        game == 7 || game == 8 ? "e00000" : "b8006e",
                        t->dbg_dout);
            if (t->dbg_z80_acc && z80_log) {
                unsigned a = t->dbg_z80_addr;
                bool io = t->dbg_z80_io;
                if (io || a >= 0x4000)
                    fprintf(z80_log, "%.12f %c %c %0*x %02x\n", (double)t->dbg_z80_time / 32e6,
                            io ? 'Z' : 'M', t->dbg_z80_wr ? 'W' : 'R', io ? 2 : 4, io ? a & 0xff : a,
                            t->dbg_z80_data);
            }
            if (t->dbg_ym_sample) { ym_out.push_back((int16_t)t->dbg_ym_left); ym_out.push_back((int16_t)t->dbg_ym_right); }
        }

#ifdef ANALOGIZER
        // ---- the cartridge slot, at each clk_vid edge
        if (vid_rose) {
            uint8_t b3 = t->anz_bank3, b2 = t->anz_bank2, b1 = t->anz_bank1;
            uint8_t misc = (t->anz_bank0_dir & 1) | (t->anz_bank1_dir & 1) << 1 | (t->anz_bank2_dir & 1) << 2 |
                           (t->anz_bank3_dir & 1) << 3 | (t->anz_pin30 & 1) << 4 | (t->anz_pin30_dir & 1) << 5 |
                           (t->anz_pwroff & 1) << 6 | (t->anz_pin31_dir & 1) << 7;
            if (anz_raw) {
                anz_buf.push_back(b3); anz_buf.push_back(b2); anz_buf.push_back(b1); anz_buf.push_back(misc);
                anz_buf.push_back((uint8_t)((t->anz_pin31_in & 1) << 7 | (t->anz_bank0 & 0xf)));
            }
            if (!(t->anz_cfg & 0x20)) {
                anz_off_clocks++;
                // the template's: banks 1-3 inputs, bank0 an output at F,
                // pin30 driven low, pwroff low, pin31 an input
                if ((misc & 0xdf) != 0x01 || t->anz_bank0 != 0xf) anz_idle_bad++;
            }
            // the pads: shift registers on the latch (bank1[7]) and clock (bank1[6])
            bool lat = b1 >> 7 & 1, clk = b1 >> 6 & 1;
            if (!anz_pad.empty()) {
                bool db15 = anz_pad == "db15";
                bool load = db15 ? !lat : lat;          // DB15's 74HC165s load on a low latch
                if (load) anz_idx = 0;
                else if (clk && !anz_clk_prev) anz_idx++;
                anz_clk_prev = clk;
                auto bit = [&](int pad, int i) -> int {   // 0 pressed, 1 released
                    if (db15) return (i < 24 && (anz_held_db15 >> i & 1)) ? 0 : 1;
                    if (i >= 16) return 0;            // low after the sixteenth, as a pad is
                    return (i < 12 && (anz_held[pad] >> i & 1)) ? 0 : 1;
                };
                int d1 = bit(0, anz_idx), d2 = db15 ? 1 : bit(1, anz_idx);
                t->anz_bank0_in = 0xc | d2 << 1 | d1;  // IO3 = bank0[4], IN7 = bank0[5]
                t->anz_pin31_in = db15 ? d1 : 1;       // DB15's data twice (crossed cables)
            }
        }
#endif

#ifdef APF_VIDEO
        // ---- the Pocket's video bus, at each clk_pix edge
        if (pix_rose) {
            pix_rose = false;
            av.step(t->apf_rgb, t->apf_de, t->apf_hs, t->apf_vs, t->ref_rgb, t->ref_de, t->ref_hs, t->ref_vs,
                    t->underscan, frame);
        }
        if (av_reset > 0 && --av_reset == 0) {
            t->rst = t->rst_cpu = t->rst_vid = 0;
            av.cut = av.on = false;            // plain from here to the next vsync
        }
#endif

        // ---- video capture, at each clk_vid edge
        if (vid_rose && t->ce_pix) {
            int hb = t->hblank, vb = t->vblank;
            if (!hb && !vb) {
                if (x < 320 && y < 240) {
                    uint8_t* px = &img[(y * 320 + x) * 3];
                    px[0] = t->r; px[1] = t->g; px[2] = t->b;
                }
                x++;
            }
            if (hb && !prev_hb && !vb) {
                y++; x = 0;
#ifdef APF_VIDEO
                if (y == 100) {
                    for (auto& u : usc_plan) {
                        if (frame == u.first)  t->underscan = 1;
                        if (frame == u.second) t->underscan = 0;
                    }
                    if (frame == reset_at) {
                        reset_at = -1;
                        t->rst = t->rst_cpu = t->rst_vid = 1;
                        av_reset = 64 * 3;
                        av.whole = false;
                        av.cut = true;
                    }
                }
#endif
            }
            if (vb && !prev_vb) {
                if (trace) fprintf(trace, "# frame %d\n", frame);
                if (replay >= 0 && loaded_frame >= 0 && frame == loaded_frame + 4) {
                    char fn[512];
                    snprintf(fn, sizeof fn, "%s/frame_%05d.ppm", outdir.c_str(), replay);
                    FILE* f = fopen(fn, "wb");
                    fprintf(f, "P6\n320 240\n255\n");
                    fwrite(img.data(), 1, img.size(), f);
                    fclose(f);
                    std::vector<uint16_t> spr(320 * 240);
#ifdef POCKET_MEM
                    // the page on screen this frame: its chip, word y * 512 + x
                    {
                        auto& c0 = t->rootp->cave68000_psim__DOT__chip__BRA__0__KET____DOT__dev__DOT__mem;
                        auto& c1 = t->rootp->cave68000_psim__DOT__chip__BRA__1__KET____DOT__dev__DOT__mem;
                        bool one = t->dbg_fb_read_page & 1;
                        for (int yy = 0; yy < 240; yy++)
                            for (int xx = 0; xx < 320; xx++)
                                spr[yy * 320 + xx] = one ? c1[yy * 512 + xx] : c0[yy * 512 + xx];
                    }
#else
                    // the page on screen this frame: rows of 512 pixels, four to a word
                    uint32_t page = (uint32_t)t->dbg_fb_read_page << 16;
                    for (int yy = 0; yy < 240; yy++)
                        for (int xx = 0; xx < 320; xx++)
                            spr[yy * 320 + xx] = (uint16_t)(fbmem[(page + yy * 128 + xx / 4) & ((1u << 18) - 1)] >> (16 * (xx % 4)));
#endif
#ifdef ANALOGIZER
                    anz_write(replay);
#endif
                    snprintf(fn, sizeof fn, "%s/sprites_%05d.bin", outdir.c_str(), replay);
                    f = fopen(fn, "wb");
                    fwrite(spr.data(), 2, spr.size(), f);
                    fclose(f);
                    replay_done = true;
                }
                if (all_frames || dumps.count(frame)) {
                    char fn[512];
                    snprintf(fn, sizeof fn, "%s/frame_%05d.ppm", outdir.c_str(), frame);
                    FILE* f = fopen(fn, "wb");
                    fprintf(f, "P6\n320 240\n255\n");
                    fwrite(img.data(), 1, img.size(), f);
                    fclose(f);
#ifdef ANALOGIZER
                    anz_write(frame);
#endif
                }
#ifdef ANALOGIZER
                anz_prev.swap(anz_buf);
                anz_buf.clear();
                if (anz_keys) {
                    // what was held this frame, and the controls it gave
                    int k = frame >= 20 ? ((frame - 20) / 4) % (pad_n + 1) : pad_n;   // pad_n: nothing held
                    int k2 = k < pad_n ? (k + 1) % pad_n : pad_n;
                    fprintf(anz_keys, "%d,%s,%s,%04x,%04x,%d\n", frame, k < pad_n ? pad_names[k] : "-",
                            k2 < pad_n ? pad_names[k2] : "-", (unsigned)t->anz_key1, (unsigned)t->anz_key2,
                            (int)t->anz_p1_snac);
                    int n = frame + 1 >= 20 ? ((frame + 1 - 20) / 4) % (pad_n + 1) : pad_n;
                    int n2 = n < pad_n ? (n + 1) % pad_n : pad_n;
                    if (anz_pad == "db15") {
                        anz_held_db15 = (n < pad_n ? 1u << db15_p1[n] : 0) | (n2 < pad_n ? 1u << db15_p2[n2] : 0);
                    } else {
                        anz_held[0] = n < pad_n ? 1u << n : 0;
                        anz_held[1] = n2 < pad_n ? 1u << n2 : 0;
                    }
                }
#endif
#ifdef POCKET_MEM
                fbr_f = (uint16_t)(t->fb_rows_read - rows_r_prev);
                fbw_f = (uint16_t)(t->fb_rows_written - rows_w_prev);
                rows_r_prev = t->fb_rows_read; rows_w_prev = t->fb_rows_written;
#endif
                fprintf(stats, "%d,%llu,%llu,%llu,%06x,%llu,%llu,%llu,%llu,%llu,%llu,%llu", frame,
                        (unsigned long long)cyc, (unsigned long long)bus_f,
                        (unsigned long long)max_wait, max_wait_addr,
                        (unsigned long long)irq_f, (unsigned long long)swap_f,
                        (unsigned long long)sprb_f, (unsigned long long)fbr_f, (unsigned long long)fbw_f,
                        (unsigned long long)snd_max_f, (unsigned long long)snd_late_f);
                fprintf(stats, ",%llu", (unsigned long long)as_clk_f);
                as_clk_f = 0;
#ifdef POCKET_MEM
                // the longest draw (clk from a swap to the last row written
                // after it) and the longest a line read waited for its first row
                fprintf(stats, ",%llu,%u", (unsigned long long)draw_max_f, (unsigned)t->fb_rd_wait_max);
                for (int p = 0; p < 8; p++) {
                    fprintf(stats, ",%llu", (unsigned long long)req_max_f[p]);
                    req_max[p] = std::max(req_max[p], req_max_f[p]); req_max_f[p] = 0;
                }
                draw_max = std::max(draw_max, draw_max_f); draw_max_f = 0;
#endif
                fprintf(stats, "\n");
                fflush(stats);
                if (ymz_log) fprintf(ymz_log, "# frame %d %.12f\n", frame, (snd_started + 0.5) / snd_rate);
                if (oki_log) fprintf(oki_log, "# frame %d %.12f\n", frame, (oki_begun + 0.5) / 15984.0);
                bus_f = irq_f = swap_f = sprb_f = fbr_f = fbw_f = 0;
                snd_max_f = snd_late_f = 0;
                max_wait = 0; max_wait_addr = 0;
                if (frame % 10 == 0) fprintf(stderr, "frame %d  cycles %llu\n", frame, (unsigned long long)cyc);
                if (after) {
                    fprintf(after, "%d %08x %08x\n", after_k++, crc_add(0, img.data(), img.size()), snd_crc);
                    snd_crc = 0;
                    fflush(after);
                }
                frame++;
                // the inputs for the frame now begun, set where MAME's
                // notifier for the one just ended sets them
                apply_inputs(frame + plan_offset);
                y = 0; x = 0;
            }
            if (!vb && prev_vb) { y = 0; x = 0; }
            prev_hb = hb; prev_vb = vb;
        }
    }

    if (trace) fclose(trace);
    if (after) fclose(after);
    if (after_snd) fclose(after_snd);
    if (snd_chg) fclose(snd_chg);
#ifdef POCKET_MEM
    if (in_log) fclose(in_log);
#endif
    if (br || save_path || load_path)
        fprintf(stderr, "state: window words %u; the slowest bus word %u clocks, the slowest EEPROM word %u "
                "(the engine allows 11 of its 13)%s\n", w_words, w_slow_bus, w_slow_ee,
                w_err_seen ? "; THE ENGINE SAID ERROR during a transfer" : "");
    if (save_path && wst != W_DONE) { fprintf(stderr, "state: the save never let go\n"); return 1; }
    if (load_path && wst != W_DONE) { fprintf(stderr, "state: the load never let go\n"); return 1; }
    fclose(stats);
    if (ssm) fclose(ssm);
    if (ymz_log) fclose(ymz_log);
    if (oki_log) fclose(oki_log);
    if (z80_log) fclose(z80_log);
    if (oki_samples_path && !ym_out.empty()) {
        std::string fn = std::string(oki_samples_path) + "_ym.raw";
        FILE* f = fopen(fn.c_str(), "wb");
        if (!f) { perror(fn.c_str()); return 1; }
        fwrite(ym_out.data(), 2, ym_out.size(), f);
        fclose(f);
    }
    if (oki_samples_path)
        for (int c = 0; c < 2; c++) {
            std::string fn = std::string(oki_samples_path) + "." + std::to_string(c);
            FILE* f = fopen(fn.c_str(), "wb");
            if (!f) { perror(fn.c_str()); return 1; }
            fwrite(oki_out[c].data(), 4, oki_out[c].size(), f);
            fclose(f);
        }
    if (ymz_trace) fclose(ymz_trace);
    if (wav_path) {
        FILE* f = fopen(wav_path, "wb");
        if (!f) { perror(wav_path); return 1; }
        auto u32 = [&](uint32_t v) { fwrite(&v, 4, 1, f); };
        auto u16 = [&](uint16_t v) { fwrite(&v, 2, 1, f); };
        uint32_t bytes = wav.size() * 2, rate = (uint32_t)snd_rate;
        fwrite("RIFF", 1, 4, f); u32(36 + bytes); fwrite("WAVEfmt ", 1, 8, f);
        u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16);
        fwrite("data", 1, 4, f); u32(bytes);
        fwrite(wav.data(), 2, wav.size(), f);
        fclose(f);
    }
    if (snd_started > 0)
        fprintf(stderr, "sound: %ld samples, %llu late\n", snd_started, (unsigned long long)snd_late);
#ifdef POCKET_MEM
    fprintf(stderr, "memory models: %u SDRAM violations, %u PSRAM violations, %u SRAM violations; "
            "longest draw %llu clk, longest line read wait %u clk\n",
            (unsigned)t->sdram_violations, (unsigned)t->psram_violations, (unsigned)t->sram_violations,
            (unsigned long long)draw_max, (unsigned)t->fb_rd_wait_max);
    fprintf(stderr, "longest request to acknowledge, clk: program %llu, samples %llu, layers %llu %llu %llu, sprites %llu %llu, "
            "the fourth layer %llu\n",
            (unsigned long long)req_max[0], (unsigned long long)req_max[1], (unsigned long long)req_max[2],
            (unsigned long long)req_max[3], (unsigned long long)req_max[4], (unsigned long long)req_max[5],
            (unsigned long long)req_max[6], (unsigned long long)req_max[7]);
    if (getenv("LAT_HIST"))
        for (int i = 0; i < 128; i++) if (lat_hist[i]) fprintf(stderr, "  layer line read %3d clk: %llu\n", i, (unsigned long long)lat_hist[i]);
#endif
#ifdef ANALOGIZER
    if (anz_keys) fclose(anz_keys);
    fprintf(stderr, "analogizer: word taken %08x; pins off the template's on %llu of %llu clocks with it off; "
            "Pocket screen %s\n", (unsigned)t->anz_cfg, (unsigned long long)anz_idle_bad,
            (unsigned long long)anz_off_clocks, t->anz_pocket_off ? "off" : "on");
#endif
    if (getenv("AS_HIST"))
        for (int i = 0; i < 64; i++) if (as_hist[i]) fprintf(stderr, "  AS held %2d clk_cpu: %llu\n", i, (unsigned long long)as_hist[i]);
    if (replay >= 0 && !replay_done) {
        fprintf(stderr, loaded_frame < 0 ? "the loader never finished\n" : "ran out of frames\n");
        return 1;
    }
    bool ok = true;
#ifdef APF_VIDEO
    ok = av.report(outdir);
#endif
    t->final();
    delete t;
    return ok ? 0 : 1;
}
