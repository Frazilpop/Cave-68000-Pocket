// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 (Pocket) — Air Gallet's and Sailor Moon's sound board on its own
// (or, built with PWR, Power Instinct 2's and Gogetsuji Legends'):
// rtl/cave/SoundZ80.sv driven by the 68000's side of a sound-board log
// (tools/mame_cave_z80.lua's), its Z80's accesses held to MAME's.
//
//   tb_z80 <log> <set.rom> [--seconds S] [--lat N] [--mem] [--out PREFIX]
//          [--log FILE] [--quiet] [--gain N] [--ss-cmd N D[,D...]]
//
// The 68000's sound commands (C W b8006e) are written to the latch on the
// clock of their time, llround(t * 32 MHz); its reads of the reply FIFO
// (C R b8006e) take the FIFO's head on theirs, and what they take is compared
// with what MAME's 68000 read. The board's reset is MAME's time 0. The sound
// ROM port serves the image's Z80, OKI 0 and OKI 1 regions (from 0x400080,
// build_rom.py's layout for games 9 and 10), --lat clocks after a read is
// taken (default 12). PWR: the latch is written at e00000 and the FIFO read
// at d80000, and the image's regions start at 0x300080 (games 7 and 8).
//
// Compared, access for access, with the log's: every I/O access of the Z80
// (Z lines: port, direction, data, and the clock it was made on, less the
// clocks the Z80 was behind its own time), and with --mem every memory access
// at 4000-ffff (M lines; the log must be a Z80_MEM=1 one). The first that
// differs is printed with the ones before it; the times' differences are
// counted. One thing is let by, and counted: bits 3 and 5 of an F that PUSH AF
// writes or POP AF reads back. After BIT n,(HL) MAME takes those two
// undocumented flags from the Z80's internal WZ register, which TV80 has not
// got; no instruction tests them.
//
// --log FILE writes the board's own accesses in the log's format, at the
// Z80's own time, for sim/ym2151/tb_ym2151 and tools/pocket/oki_model.py
// --z80. --out PREFIX writes PREFIX_ym.raw (the YM2151's samples, int16 left
// and right at 62,500 Hz), PREFIX.0 and PREFIX.1 (each OKI's, int32 as
// oki_model.py's --out) and PREFIX_mix.raw (the board's output, int16 at
// 88,200 Hz), at --gain N (1024 = 1.0, the default: MAME's levels). PWR: PREFIX_ym.raw is the YM2203's FM (int16, one channel, at
// 111,111 Hz) and PREFIX_ssg.raw its SSG as the mix is given it, every 64
// clocks (uint16) – sim/ym2203/tb_ym2203 --out's.
//
// --ss-cmd N D,... puts the sound board through a save state and a load, as
// cave68000_state does it, D clocks after every Nth command from the 68000
// (the Ds taken in turn): the Z80 parked at its next boundary (io_ss_park),
// at the quiet point the board frozen and every word of the save state's
// sound region (0200-2fff) read out, the Z80 put back as a save does; then
// the board reset, the words written back, the Z80 put back as a load does,
// the line cache emptied, and the board let go. The bench's own clock stands
// still meanwhile, so the rest of the log must still be equal access for
// access and on its clock. The saves are counted by what they caught: the
// Z80 in an interrupt (IFF1 clear), a command waiting (its NMI pending), a
// reply in the FIFO.
#include "VSoundZ80.h"
#include "VSoundZ80___024root.h"
#include "verilated.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

static const double CLOCK = 32000000.0;
#ifdef PWR
static const size_t Z80_REGION = 0x300080, Z80_SIZE = 0x820000;   // build_rom.py OFFSETS[7]["z80"]
static const int LATCH_W = 0xe00000, REPLY_R = 0xd80000, LOAD_WORDS = 16384;
#else
static const size_t Z80_REGION = 0x400080, Z80_SIZE = 0x480000;   // build_rom.py OFFSETS[9]["z80"]
static const int LATCH_W = 0xb8006e, REPLY_R = 0xb8006e, LOAD_WORDS = 8192;
#endif

struct Cmd { long long cyc; bool rd; int data; };
struct Acc { long long cyc; char kind; bool wr; int addr; int data; double t; };

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  if (argc < 3) {
    fprintf(stderr, "usage: tb_z80 <log> <set.rom> [--seconds S] [--lat N] [--mem] [--out PREFIX] [--log FILE] [--quiet]\n");
    return 2;
  }
  double seconds = 1e9;
  int lat = 12;
  int gain = 1024;          // the mix's (CaveSoundGain): MAME's levels
  long long base = 0;       // the clocks every access is expected off MAME's
  int showOff = 0;          // print this many accesses off base
  bool mem = false, quiet = false;
  const char *out = nullptr, *logOut = nullptr;
  int ssEvery = 0;
  std::vector<long long> ssDelays;
  for (int i = 3; i < argc; i++) {
    if (!strcmp(argv[i], "--seconds") && i + 1 < argc) seconds = atof(argv[++i]);
    else if (!strcmp(argv[i], "--lat") && i + 1 < argc) lat = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--gain") && i + 1 < argc) gain = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--mem")) mem = true;
    else if (!strcmp(argv[i], "--out") && i + 1 < argc) out = argv[++i];
    else if (!strcmp(argv[i], "--log") && i + 1 < argc) logOut = argv[++i];
    else if (!strcmp(argv[i], "--quiet")) quiet = true;
    else if (!strcmp(argv[i], "--base") && i + 1 < argc) base = atoll(argv[++i]);
    else if (!strcmp(argv[i], "--show-off") && i + 1 < argc) showOff = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--ss-cmd") && i + 2 < argc) {
      ssEvery = atoi(argv[++i]);
      for (char *t = strtok(argv[++i], ","); t; t = strtok(nullptr, ",")) ssDelays.push_back(atoll(t));
    }
  }

  // ---------------------------------------------------------------- the log
  std::vector<Cmd> cmds;
  std::vector<Acc> want;
  double endT = 0;
  {
    FILE *f = fopen(argv[1], "r");
    if (!f) { perror(argv[1]); return 1; }
    char line[256];
    while (fgets(line, sizeof line, f)) {
      if (line[0] == '#') {
        double t;
        if (sscanf(line, "# frame %*d %lf", &t) == 1 && t <= seconds) endT = t;
        continue;
      }
      double t; char k, rw; unsigned a, d;
      if (sscanf(line, "%lf %c %c %x %x", &t, &k, &rw, &a, &d) != 5) continue;
      if (t > seconds) continue;
      long long cyc = llround(t * CLOCK);
      if (k == 'C') {
        if ((int)a == (rw == 'R' ? REPLY_R : LATCH_W)) cmds.push_back({cyc, rw == 'R', (int)d});
      } else if (k == 'Z' || (k == 'M' && mem)) {
        want.push_back({cyc, k, rw == 'W', (int)a, (int)d, t});
      }
    }
    fclose(f);
  }
  std::stable_sort(cmds.begin(), cmds.end(), [](const Cmd &x, const Cmd &y) { return x.cyc < y.cyc; });
  std::stable_sort(want.begin(), want.end(), [](const Acc &x, const Acc &y) { return x.cyc < y.cyc; });
  if (seconds > 1e8) seconds = endT;
  long long endCyc = llround(seconds * CLOCK);

  std::vector<uint8_t> rom;
  {
    FILE *f = fopen(argv[2], "rb");
    if (!f) { perror(argv[2]); return 1; }
    fseek(f, 0, SEEK_END);
    rom.resize(ftell(f));
    fseek(f, 0, SEEK_SET);
    if (fread(rom.data(), 1, rom.size(), f) != rom.size()) { perror(argv[2]); return 1; }
    fclose(f);
  }
  if (rom.size() < Z80_REGION + Z80_SIZE) { fprintf(stderr, "%s: too small for this board\n", argv[2]); return 1; }

  fprintf(stderr, "%zu commands and reply reads, %zu accesses to match, %.3f s\n", cmds.size(), want.size(), seconds);

  // -------------------------------------------------------------- the board
  VSoundZ80 *top = new VSoundZ80;
  auto tick = [&]() {
    top->clock = 0; top->io_load_clock = 0; top->eval();
    top->clock = 1; top->io_load_clock = 1; top->eval();
  };
  top->reset = 1;
  top->io_pause = 0;
  top->io_gain = gain;
  top->io_flush = 0;
  top->io_cmd_wr = 0;
  top->io_reply_rd = 0;
  top->io_rom_wait_n = 1;
  top->io_rom_valid = 0;
  top->io_ss_hold = 0; top->io_ss_park = 0; top->io_ss_own = 0; top->io_ss_we = 0;
  top->io_ss_zgo = 0; top->io_ss_zsave = 0; top->io_ss_addr = 0; top->io_ss_d = 0;
  top->io_load_wr = 1;
  for (int w = 0; w < LOAD_WORDS; w++) {
    top->io_load_addr = w;
    top->io_load_data = rom[Z80_REGION + 2 * w] | (rom[Z80_REGION + 2 * w + 1] << 8);
    tick();
  }
  top->io_load_wr = 0;
  for (int i = 0; i < 4; i++) tick();
  // IX and IY as MAME's Z80 starts them (undefined on the chip, and here
  // whatever they were): Power Instinct 2's program pushes IY before it sets it
  for (int r : {3, 7}) {
    top->rootp->SoundZ80__DOT__z80__DOT__i_reg__DOT__RegsH[r] = 0xff;
    top->rootp->SoundZ80__DOT__z80__DOT__i_reg__DOT__RegsL[r] = 0xff;
  }
  top->reset = 0;

  FILE *flog = logOut ? fopen(logOut, "w") : nullptr;
  if (flog) fprintf(flog, "# board\n");
  std::vector<int16_t> ymOut, mixOut;
  std::vector<uint16_t> ssgOut;
  std::vector<int32_t> oki0Out, oki1Out;

  size_t ci = 0, wi = 0;
  long long matched = 0, firstBad = -1;
  long long timeDiff = 0, maxLate = 0, holdClocks = 0, accesses = 0, lateIo = 0;
  std::map<long long, long long> diffHist;
  long long flagsOff = 0; int opcode = 0;   // the instruction's (its last M1)
  long replyBad = 0, replyReads = 0, replyTaken = 0;
  // the port
  bool busy = false, portErr = false; long long readyAt = 0; uint32_t portAddr = 0;
  std::vector<Acc> recent;
  long long now = 0;   // every clock, the save state's too (the port's time)
  auto portBefore = [&]() {
    top->io_rom_valid = 0;
    if (busy && now >= readyAt) {
      top->io_rom_valid = 1;
      top->io_rom_dout = rom[Z80_REGION + portAddr];
      busy = false;
    }
    top->io_rom_wait_n = !busy;
    top->clock = 0; top->eval();
    // the board's freezer answers only the address it is shown
    if (busy && top->io_rom_addr != portAddr && !portErr) {
      portErr = true;
      printf("port: address %06x shown while %06x is outstanding, at %.9f s\n", (unsigned)top->io_rom_addr,
             portAddr, now / CLOCK);
    }
    if (top->io_rom_rd && !busy) {
      busy = true;
      readyAt = now + lat;
      portAddr = top->io_rom_addr;
      if (Z80_REGION + portAddr >= rom.size()) portAddr = 0;
    }
  };

  // ---- the save state (--ss-cmd)
  long long ssCmds = 0, ssAt = -1, ssAsked = 0;
  size_t ssNext = 0;
  int ssPhase = 0;          // 0 none, 1 parking, 2 quiet seen: freeze after this clock
  long ssDone = 0, ssInt = 0, ssNmi = 0, ssReply = 0, ssLatchNew = 0, ssFail = 0;
  long long ssParkMax = 0;
  std::vector<uint16_t> ssWords(0x3000);
  auto ssTick = [&]() {     // a clock with the board frozen
    portBefore();
    top->clock = 1; top->eval();
    top->io_ss_we = 0; top->io_ss_zgo = 0; top->io_flush = 0;
    now++;
  };
  auto ssWaitDone = [&](const char *what) {
    for (int k = 0; k < 4000; k++) { ssTick(); if (top->io_ss_zdone) return true; }
    printf("save state: the Z80 not put back (%s) at %.9f s\n", what, now / CLOCK);
    ssFail++;
    return false;
  };
  auto ssCycle = [&]() {
    top->io_ss_park = 0; top->io_pause = 1; top->io_ss_hold = 1; top->io_ss_own = 1;
    ssTick();
    for (int a = 0x200; a < 0x3000; a++) {
      if (a >= 0x640 && a < 0x2000) { ssWords[a] = 0; continue; }
      top->io_ss_addr = a;
      for (int k = 0; k < 6; k++) ssTick();
      top->clock = 0; top->eval();
      ssWords[a] = top->io_ss_q;
    }
    uint16_t misc = ssWords[0x604], w1 = ssWords[0x611];
    if (!(misc & 0x40)) ssInt++;
    if (w1 & 0x400) ssNmi++;
    if (!(w1 & 0x200)) ssReply++;
    top->io_ss_zgo = 1; top->io_ss_zsave = 1;
    if (!ssWaitDone("save")) return;
    uint64_t st = top->rootp->SoundZ80__DOT__stime;
    // a load: the board reset under the freeze, the words written back
    top->reset = 1;
    for (int k = 0; k < 128; k++) ssTick();
    top->reset = 0;
    for (int k = 0; k < 64; k++) ssTick();
    for (int a = 0x200; a < 0x3000; a++) {
      if (a >= 0x640 && a < 0x2000) continue;
      top->io_ss_addr = a; top->io_ss_d = ssWords[a]; top->io_ss_we = 1;
      ssTick();
      for (int k = 0; k < 3; k++) ssTick();
    }
    top->io_ss_zgo = 1; top->io_ss_zsave = 0;
    if (!ssWaitDone("load")) return;
    top->io_flush = 1;
    for (int k = 0; k < 64; k++) ssTick();
    top->rootp->SoundZ80__DOT__stime = st;      // the bench's clock, not the board's state
    top->io_ss_own = 0; top->io_ss_hold = 0; top->io_pause = 0;
    ssDone++;
  };

  for (long long n = 0; n < endCyc; n++) {
    top->io_cmd_wr = 0;
    top->io_reply_rd = 0;
    while (ci < cmds.size() && cmds[ci].cyc <= n) {
      const Cmd &c = cmds[ci++];
      if (!c.rd) {
        top->io_cmd_wr = 1;
        top->io_cmd_data = c.data;
        if (ssEvery && ++ssCmds % ssEvery == 0 && ssAt < 0 && ssPhase == 0) {
          ssAt = n + ssDelays[ssNext]; ssNext = (ssNext + 1) % ssDelays.size();
        }
      } else {
        replyReads++;
        top->clock = 0; top->eval();
        int got = top->io_reply_empty ? 0x00ff : (top->io_reply & 0xffff);
        if (!top->io_reply_empty) { top->io_reply_rd = 1; replyTaken++; }
        if (got != c.data) {
          if (replyBad == 0 && !quiet)
            printf("reply read at %.9f s: MAME %04x, board %04x\n", c.cyc / CLOCK, c.data, got);
          replyBad++;
        }
      }
    }
    // the save state: the park asked for D clocks after the command
    if (ssAt >= 0 && n >= ssAt) { ssAt = -1; ssPhase = 1; ssAsked = n; top->io_ss_park = 1; }
    // the port: one read at a time, lat clocks
    portBefore();
    if (top->dbg_hold) holdClocks++;
    top->clock = 1; top->eval();
    now++;

    if (top->dbg_acc) {
      accesses++;
      long long late = top->dbg_acc_late;
      long long cyc = (long long)top->dbg_acc_time;   // the sound board's own clock
      if (late > maxLate) maxLate = late;
      if (late > 0 && top->dbg_acc_io) lateIo++;
      int addr = top->dbg_acc_addr, data = top->dbg_acc_data;
      bool io = top->dbg_acc_io, wr = top->dbg_acc_wr;
      bool m1 = top->dbg_acc_m1;
      if (m1) opcode = data;
      bool logged = io || (!m1 && addr >= 0x4000) || (m1 && addr >= 0x4000);
      if (io) addr &= 0xff;
      if (logged && flog)
        fprintf(flog, "%.12f %c %c %0*x %02x\n", cyc / CLOCK, io ? 'Z' : 'M', wr ? 'W' : 'R', io ? 2 : 4, addr, data);
      if (logged && (io || mem)) {
        Acc a{cyc, io ? 'Z' : 'M', wr, addr, data, cyc / CLOCK};
        if (firstBad < 0) {
          if (wi < want.size()) {
            const Acc &w = want[wi];
            if (w.kind == a.kind && w.wr == a.wr && w.addr == a.addr &&
                (w.data == a.data || (!io && !m1 && opcode == (wr ? 0xf5 : 0xf1) && ((w.data ^ a.data) & ~0x28) == 0))) {
              if (w.data != a.data) flagsOff++;
              matched++;
              long long d = cyc - w.cyc - base;
              diffHist[d]++;
              if (d != 0) {
                timeDiff++;
                if (showOff > 0) {
                  showOff--;
                  printf("  off %+lld: MAME %.9f %c %c %04x %02x (previous at %.9f)\n", d, w.t, w.kind,
                         w.wr ? 'W' : 'R', w.addr, w.data, wi ? want[wi - 1].t : 0.0);
                }
              }
              wi++;
            } else {
              firstBad = (long long)wi;
              if (!quiet) {
                printf("access %lld differs:\n", (long long)wi);
                size_t from = wi >= 6 ? wi - 6 : 0;
                for (size_t j = from; j < wi + 6 && j < want.size(); j++)
                  printf("  MAME  %.9f %c %c %04x %02x%s\n", want[j].t, want[j].kind, want[j].wr ? 'W' : 'R',
                         want[j].addr, want[j].data, j == wi ? "   <-" : "");
                for (auto &r : recent)
                  printf("  board %.9f %c %c %04x %02x\n", r.t, r.kind, r.wr ? 'W' : 'R', r.addr, r.data);
                printf("  board %.9f %c %c %04x %02x   <-\n", a.t, a.kind, a.wr ? 'W' : 'R', a.addr, a.data);
              }
            }
          }
          recent.push_back(a);
          if (recent.size() > 6) recent.erase(recent.begin());
        }
      }
    }
#ifdef PWR
    if (top->dbg_ym_sample) ymOut.push_back((int16_t)top->dbg_ym_left);
    if (!top->rootp->SoundZ80__DOT__sreset && top->rootp->SoundZ80__DOT__stime % 64 == 33) ssgOut.push_back(top->dbg_ssg);
#else
    if (top->dbg_ym_sample) { ymOut.push_back((int16_t)top->dbg_ym_left); ymOut.push_back((int16_t)top->dbg_ym_right); }
#endif
    if (top->dbg_oki_sv0) oki0Out.push_back((int32_t)(top->dbg_oki_s0 << 12) >> 12);
    if (top->dbg_oki_sv1) oki1Out.push_back((int32_t)(top->dbg_oki_s1 << 12) >> 12);
    if (top->io_audio_valid) mixOut.push_back((int16_t)top->io_audio);
    if (top->io_overrun && !quiet) printf("overrun at %.9f s\n", n / CLOCK);
    if (ssPhase == 2) { ssPhase = 0; ssCycle(); }
    else if (ssPhase == 1) {
      if (top->io_ss_quiet) { ssPhase = 2; if (n - ssAsked > ssParkMax) ssParkMax = n - ssAsked; }
      else if (n - ssAsked > 2000000) {
        printf("save state: no quiet point in 2,000,000 clocks from %.9f s\n", ssAsked / CLOCK);
        ssFail++; ssPhase = 0; top->io_ss_park = 0;
      }
    }
  }

  size_t toMatch = want.size();
  printf("%s: %lld of %zu accesses equal%s", argv[1], matched, toMatch,
         firstBad < 0 ? (wi == toMatch ? " (all)" : " (the board stopped short)") : "");
  if (firstBad >= 0) printf(", the first to differ %lld", firstBad);
  printf("\n  on MAME's clock %lld, off it %lld:", matched - timeDiff, timeDiff);
  int shown = 0;
  for (auto &h : diffHist)
    if (h.first != 0 && shown++ < 12) printf(" %+lld x%lld", h.first, h.second);
  printf("\n  the Z80 stood %lld clocks for the banked ROM, at most %lld behind; %lld accesses in all,"
         " %lld to a port while behind\n", holdClocks, maxLate, accesses, lateIo);
  if (flagsOff) printf("  AF pushed or popped with its undocumented flags (bits 3, 5) not MAME's: %lld\n", flagsOff);
  printf("  reply reads: %ld, %ld taken, %ld not what MAME's 68000 read\n", replyReads, replyTaken, replyBad);
#ifdef PWR
  printf("  samples: YM2203 %zu, OKI %zu / %zu, out %zu\n", ymOut.size(),
#else
  printf("  samples: YM2151 %zu, OKI %zu / %zu, out %zu\n", ymOut.size() / 2,
#endif
         oki0Out.size(), oki1Out.size(), mixOut.size());
  if (ssEvery)
    printf("  save states: %ld saved and loaded, %ld failed; caught the Z80 in an interrupt %ld, a command"
           " waiting %ld, a reply in the FIFO %ld; the quiet point at most %lld clocks after the park\n",
           ssDone, ssFail, ssInt, ssNmi, ssReply, ssParkMax);
  if (flog) fclose(flog);
  if (out) {
    std::string p(out);
    FILE *f;
    if ((f = fopen((p + "_ym.raw").c_str(), "wb"))) { fwrite(ymOut.data(), 2, ymOut.size(), f); fclose(f); }
#ifdef PWR
    if ((f = fopen((p + "_ssg.raw").c_str(), "wb"))) { fwrite(ssgOut.data(), 2, ssgOut.size(), f); fclose(f); }
#endif
    if ((f = fopen((p + ".0").c_str(), "wb"))) { fwrite(oki0Out.data(), 4, oki0Out.size(), f); fclose(f); }
    if ((f = fopen((p + ".1").c_str(), "wb"))) { fwrite(oki1Out.data(), 4, oki1Out.size(), f); fclose(f); }
    if ((f = fopen((p + "_mix.raw").c_str(), "wb"))) { fwrite(mixOut.data(), 2, mixOut.size(), f); fclose(f); }
  }
  delete top;
  return (firstBad >= 0 || wi != toMatch || ssFail) ? 1 : 0;
}
