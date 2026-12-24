// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket: the board's YM2203 (rtl/cave/YM2203.sv)
// against MAME's own (ymfm, BSD-3-Clause, compiled in from
// third_party/mame/3rdparty/ymfm) on the same register writes, sample for
// sample, and against the status MAME's Z80 read.
//
//   $OBJ/tb_ym2203 <log> [--seconds S] [--ops] [--quiet] [--out PREFIX]
//
// The log is tools/mame_cave_z80.lua's: "<t> Z W 40 <reg>" and
// "<t> Z W 41 <data>" are the Z80's writes to the chip's address and data
// ports, "<t> Z R 40 <status>" its status reads and "<t> Z R 41 <data>" its
// reads of the SSG's registers, at machine time t. The chip is run as the
// board runs it: a 32 MHz clock, phiM (cen) every 8th, the timers and busy
// flag counted at the Z80's 8 MHz (cen_t every 4th, TSCALE 2), each access
// made on the clock of its time. MAME brings the chip's stream, 333,333 Hz
// (OPN_FIDELITY_MED, a sample every 12 phiM clocks), up to t – every sample k
// with k < ceil(t * rate) made – before it takes a write; the reference does
// the same, at the chip's own rate (MAME's is a whole number of hertz, a
// microsecond a second out).
//
// Reported: the FM samples that differ from ymfm's (none expected), the SSG's
// three voices each (the chip's own three samples to ymfm's four, spread as
// ssg_resampler::resample_4_3 spreads them), the first with both sides; with
// --ops, the first FM sample after which an operator's envelope state,
// attenuation or phase differ; the reads that differ from the log's. --out
// writes PREFIX_ym.raw, ymfm's FM samples (int16), and PREFIX_ssg.raw, what
// the chip holds for the mix every 64 clocks (uint16), as sim/z80's tb_z80
// does.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <vector>
#include <string>
#include "VYM2203.h"
#include "VYM2203___024root.h"
#include "verilated.h"
#include "ymfm_opn.h"

struct Access { long long cyc; bool rd; int a0; int data; };

struct Intf : ymfm::ymfm_interface {};

struct Ym2203 : ymfm::ym2203 {
  using ymfm::ym2203::ym2203;
  ymfm::ym2203::fm_engine &fm() { return m_fm; }
};

static const double CLOCK = 32000000.0;
static const long long SAMPLE_CYC = 96;    // 32 MHz / 333,333 1/3: ymfm's samples, six to the FM's one

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  if (argc < 2) { fprintf(stderr, "usage: tb_ym2203 <log> [--seconds S] [--ops]\n"); return 2; }
  double seconds = 1e9;
  bool ops = false, quiet = false;
  std::string out;
  for (int i = 2; i < argc; i++) {
    if (!strcmp(argv[i], "--seconds") && i + 1 < argc) seconds = atof(argv[++i]);
    else if (!strcmp(argv[i], "--ops")) ops = true;
    else if (!strcmp(argv[i], "--quiet")) quiet = true;
    else if (!strcmp(argv[i], "--out") && i + 1 < argc) out = argv[++i];
  }
  std::vector<Access> acc;
  FILE *f = fopen(argv[1], "r");
  if (!f) { perror(argv[1]); return 1; }
  char line[256];
  while (fgets(line, sizeof line, f)) {
    double t; char k, rw; unsigned port, data;
    if (sscanf(line, "%lf %c %c %x %x", &t, &k, &rw, &port, &data) != 5) continue;
    if (k != 'Z' || (port != 0x40 && port != 0x41)) continue;
    if (t > seconds) break;
    acc.push_back({llround(t * CLOCK), rw == 'R', (int)(port & 1), (int)data});
  }
  fclose(f);
  long long lastCyc = acc.empty() ? 0 : acc.back().cyc;
  long nsamp = seconds < 1e8 ? (long)(seconds * CLOCK / SAMPLE_CYC) : (long)(lastCyc / SAMPLE_CYC) + 2 * 333333;
  nsamp -= nsamp % 12;
  long nw = 0, nr = 0;
  for (auto &a : acc) (a.rd ? nr : nw)++;
  fprintf(stderr, "%ld writes, %ld reads, %ld of ymfm's samples (%.2f s)\n", nw, nr, nsamp, nsamp * SAMPLE_CYC / CLOCK);

  // reference: MAME's ymfm, a write at cycle w landing before sample ceil(w / 96)
  Intf intf;
  Ym2203 chip(intf);
  chip.set_fidelity(ymfm::OPN_FIDELITY_MED);
  chip.reset();
  std::vector<int16_t> rf, rs;
  std::vector<uint32_t> rop;   // per sample, 12 operators: state << 30 | att << 20 | phase >> 10 << 10
  rf.reserve(nsamp); rs.reserve(3 * nsamp);
  size_t wi = 0;
  for (long k = 0; k < nsamp; k++) {
    while (wi < acc.size() && (acc[wi].rd || (acc[wi].cyc + SAMPLE_CYC - 1) / SAMPLE_CYC <= k)) {
      if (!acc[wi].rd) { if (acc[wi].a0) chip.write_data(acc[wi].data); else chip.write_address(acc[wi].data); }
      wi++;
    }
    ymfm::ym2203::output_data o;
    chip.generate(&o, 1);
    rf.push_back((int16_t)o.data[0]);
    for (int v = 0; v < 3; v++) rs.push_back((int16_t)o.data[1 + v]);
    if (ops)
      for (int s = 0; s < 12; s++) {
        auto *op = chip.fm().debug_operator(s);
        rop.push_back(((uint32_t)(op->debug_eg_state() - 1) << 30) | ((uint32_t)op->debug_eg_attenuation() << 20) |
                      ((op->phase() & 0x3ff) << 10));
      }
    if ((k & 0x3fffff) == 0x3fffff) fprintf(stderr, "ymfm: %ld%%\n", k * 100 / nsamp);
  }

  // the board's chip
  VYM2203 *ym = new VYM2203;
  ym->reset = 1; ym->cen = 0; ym->cen_t = 0; ym->io_wr = 0; ym->io_a0 = 0; ym->io_din = 0;
  for (int i = 0; i < 4; i++) { ym->clock = 0; ym->eval(); ym->clock = 1; ym->eval(); }
  ym->reset = 0;
  for (int i = 0; i < 40; i++) { ym->clock = 0; ym->eval(); ym->clock = 1; ym->eval(); }   // its init
  std::vector<int16_t> jf, js;      // the FM's samples; the SSG's, three voices each
  std::vector<long> jn;             // the FM's: the one of ymfm's each was begun with
  std::vector<uint8_t> pre;         // the prescaler as each of ymfm's was made: 6?
  std::vector<uint16_t> held;       // what the mix is given, every 64 clocks
  long statusDiff = 0, statusFirst = -1, busyDiff = 0, flagDiff = 0, dataDiff = 0, sumDiff = 0;
  long opsFirst = -1; int opsSlot = -1; uint32_t opsRef = 0, opsRtl = 0;
  size_t ai = 0;
  bool overrun = false;
  for (long long cyc = 0; cyc < (long long)nsamp * SAMPLE_CYC || jf.size() < jn.size(); cyc++) {
    ym->cen = (cyc & 7) == 0;
    ym->cen_t = (cyc & 3) == 0;
    ym->io_wr = 0;
    while (ai < acc.size() && acc[ai].cyc < cyc) ai++;   // two on one clock: the first taken
    if (ai < acc.size() && acc[ai].cyc == cyc) {
      const Access &a = acc[ai++];
      ym->io_a0 = a.a0;
      if (a.rd) {
        ym->clock = 0; ym->eval();
        int s = ym->io_dout;
        if (s != a.data) {
          statusDiff++;
          if (a.a0) dataDiff++;
          else {
            if ((s ^ a.data) & 0x80) busyDiff++;
            if ((s ^ a.data) & 0x03) flagDiff++;
          }
          if (statusFirst < 0) {
            statusFirst = (long)(ai - 1);
            if (!quiet) printf("read %x at %.9f s: log %02x, chip %02x\n", 0x40 + a.a0, a.cyc / CLOCK, a.data, s);
          }
        }
      } else {
        ym->io_wr = 1; ym->io_din = a.data;
      }
    }
    ym->clock = 0; ym->eval();
    if (cyc % SAMPLE_CYC == 0) pre.push_back(ym->rootp->YM2203__DOT__pre6);
    if (ym->rootp->YM2203__DOT__fmTick) jn.push_back((long)(cyc / SAMPLE_CYC));
    if (ym->rootp->YM2203__DOT__ssgDue)
      for (int v = 0; v < 3; v++) js.push_back((int16_t)ym->rootp->YM2203__DOT__amp[v]);
    ym->clock = 1; ym->eval();
    overrun |= ym->io_overrun;
    // what the board mixes: each of three for 64 clocks of 192 (128 of 384)
    if (cyc % 64 == 32) held.push_back(ym->io_ssg);
    if (ym->io_sample) {
      long k = (long)jf.size();
      jf.push_back((int16_t)ym->io_fm);
      if (ops && opsFirst < 0) {
        // (the operators' state is written back before the sample is out)
        for (int s = 0; s < 12 && opsFirst < 0; s++) {
          uint64_t v = ym->rootp->YM2203__DOT__ost[s + s / 3];
          uint32_t r = ((uint32_t)((v >> 30) & 3) << 30) | ((uint32_t)((v >> 20) & 0x3ff) << 20) |
                       ((uint32_t)((v >> 10) & 0x3ff) << 10);
          uint32_t want = rop[(size_t)jn[k] * 12 + s];
          if (r != want) { opsFirst = k; opsSlot = s; opsRef = want; opsRtl = r; }
        }
      }
    }
    if ((cyc & 0x1fffffff) == 0x1fffffff) fprintf(stderr, "chip: %lld%%\n", cyc / 96 * 100 / nsamp);
  }
  if (overrun) printf("overrun flagged\n");

  while (!jn.empty() && jn.back() >= nsamp) { jn.pop_back(); jf.pop_back(); }
  long nfm = (long)jn.size();
  if (!out.empty()) {
    std::vector<int16_t> fm;
    for (long k = 0; k < nfm; k++) fm.push_back(rf[jn[k]]);
    FILE *o;
    if ((o = fopen((out + "_ym.raw").c_str(), "wb"))) { fwrite(fm.data(), 2, fm.size(), o); fclose(o); }
    if ((o = fopen((out + "_ssg.raw").c_str(), "wb"))) { fwrite(held.data(), 2, held.size(), o); fclose(o); }
  }
  long diff = 0, nonzero = 0, first = -1, maxd = 0;
  for (long k = 0; k < nfm; k++)
    for (long n = jn[k]; n < (k + 1 < nfm ? jn[k + 1] : nsamp); n++) {
      if (rf[n] && n == jn[k]) nonzero++;
      if (rf[n] != jf[k]) {
        if (first < 0) first = k;
        diff++;
        maxd = std::max(maxd, (long)std::abs(rf[n] - jf[k]));
        break;
      }
    }
  printf("FM: %ld of %ld samples equal (%ld not silent in ymfm), %ld differ, first at %ld (%.4f s), largest difference %ld\n",
         nfm - diff, nfm, nonzero, diff, first, first < 0 ? 0 : jn[first] * SAMPLE_CYC / CLOCK, maxd);
  if (first >= 0 && !quiet)
    for (long k = first; k < first + 8 && k < nfm; k++) printf("  %ld: ymfm %6d  chip %6d\n", k, rf[jn[k]], jf[k]);
  long sdiff = 0, snz = 0, sfirst = -1;
  size_t m = 0;                     // the SSG samples made so far
  auto ssg = [&](size_t k, int v) { return k < js.size() / 3 ? (int)js[3 * k + v] : -1; };
  for (long k = 0; k < nsamp; k++) {
    // resample_4_3, resample_2_3: the samples it takes, and how many times
    int step = (int)(k & 3), n0, n1, take;
    if (pre[k]) { n0 = step; n1 = 3 - step; take = step < 3; }
    else        { n0 = k & 1 ? 1 : 2; n1 = 3 - n0; take = k & 1 ? 1 : 2; }
    size_t a = !pre[k] && !(k & 1) ? m : m - 1, b = a + 1;
    for (int v = 0; v < 3; v++) {
      int want = rs[3 * k + v];
      int got = ((n0 ? ssg(a, v) * n0 : 0) + (n1 ? ssg(b, v) * n1 : 0)) / 3;
      if (want) snz++;
      if (want != got) { if (sfirst < 0) { sfirst = k; if (!quiet) printf("  SSG voice %d, sample %ld: ymfm %d, chip %d\n", v, k, want, got); } sdiff++; }
    }
    // and evenly spread, as the board hears them: ymfm's sample is 96 clocks,
    // one of the SSG's 64, or 128
    auto sum = [&](size_t j) { return (uint16_t)(ssg(j, 0) + ssg(j, 1) + ssg(j, 2)); };
    if (k & 1) {
      size_t h = (size_t)k / 2 * 3;
      if (!pre[k] && !pre[k - 1])
        for (int j = 0; j < 3; j++) if (held[h + j] != sum(m + j - 2)) sumDiff++;
      if (pre[k] && pre[k - 1] && (k & 3) == 3 && pre[k - 3])
        for (int j = 0; j < 6; j++) if (held[h - 3 + j] != sum(m + j / 2 - 3)) sumDiff++;
    }
    m += take;
  }
  printf("SSG: %ld of %ld samples equal (%ld not silent), %ld differ, first at %ld (%.4f s); the sum held for the mix wrong %ld times\n",
         3 * nsamp - sdiff, 3 * nsamp, snz, sdiff, sfirst, sfirst * SAMPLE_CYC / CLOCK, sumDiff);
  printf("reads: %ld of %ld differ (busy %ld, timer flags %ld, SSG registers %ld)\n", statusDiff, nr, busyDiff, flagDiff, dataDiff);
  if (ops) {
    if (opsFirst < 0) printf("operators: every one equal after every sample\n");
    else printf("operators: %d differs after sample %ld: ymfm state %u att %03x phase %03x, chip state %u att %03x phase %03x\n",
                opsSlot, opsFirst, opsRef >> 30, (opsRef >> 20) & 0x3ff, (opsRef >> 10) & 0x3ff,
                opsRtl >> 30, (opsRtl >> 20) & 0x3ff, (opsRtl >> 10) & 0x3ff);
  }
  delete ym;
  return diff != 0 || sdiff != 0 || sumDiff != 0 || statusDiff != 0 || opsFirst >= 0;
}
