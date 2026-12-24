// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 (Pocket) — pocket_rom_loader against whole .rom files: what the
// SDRAM holds after a load must be the second file of a pair, byte for byte,
// and the snoop (dl_*) must be that file's every word, once, in address
// order, as the 1.2.1 loader gave it from such a file. So a save state's sum
// of the ROM (cave68000_state's rom_sum, a running rotate-and-add over the
// snoop) comes out the same from either kind of Air Gallet or Sailor Moon file.
//
//   tb_loader <file.rom> <SDRAM's file.rom> [<file> <SDRAM's file> ...]
//
// The pairs are loaded one after the other without a reset between, so a mark
// left over from one load shows in the next. For each: every word of the file
// written to SDRAM once (the write port's requests counted), the snoop checked
// as above, nothing overflowed, rom_loaded not before the snoop's last word,
// then the file's length read back through the controller. APF's words come
// about 75 clocks of clk_74a apart, with some jitter.
//
// Built with --tiles (Power Instinct 2's and Gogetsuji Legends'), each word is
// to be written and snooped once, in the file's order, at its place in the
// tile, and the sum is the file's own.
//
// The last line, "trace", is a hash of the loader's outputs on every clock:
// the plain build (--plain) and the 1.2.1 loader (OLD=1 LOADER=...) on the
// same files must print the same one.
#include "Vtb_loader.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <vector>

// where the loader puts the file's word w
static size_t place(size_t w) {
    if (!TILES || w < 0x11a0080 / 2) return w;
    auto b = [&](int k) { return w >> (k - 1) & 1; };   // the byte address's bit k
    return (w & ~(size_t)63) | b(2) << 5 | b(4) << 4 | b(6) << 3 | b(1) << 2 | b(3) << 1 | b(5);
}

static std::vector<uint8_t> load(const char* p) {
    FILE* f = fopen(p, "rb");
    if (!f) { perror(p); exit(2); }
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    std::vector<uint8_t> d(n);
    if (n <= 0 || n % 8 || fread(d.data(), 1, n, f) != (size_t)n) { fprintf(stderr, "%s: unreadable\n", p); exit(2); }
    fclose(f);
    return d;
}

int main(int argc, char** argv) {
    if (argc < 3 || !(argc & 1)) { fprintf(stderr, "usage: tb_loader <rom> <SDRAM's rom> [...]\n"); return 2; }
    Verilated::commandArgs(argc, argv);
    Vtb_loader* t = new Vtb_loader;
    srand(1);

    // half periods in thirds of a picosecond: 96 and 74.25 MHz
    const uint64_t HF = 15625, HA = 20202;
    uint64_t tf = 0, ta = 7000;

    const std::vector<uint8_t>* want = nullptr;
    size_t words = 0, next = 0, bad_dl = 0, wr_n = 0;
    uint32_t sum = 0;
    bool wr_q = false, early = false, first = true;
    uint64_t trace = 1469598103934665603ull;
    auto word = [](const std::vector<uint8_t>& d, size_t w) { return (uint16_t)(d[2 * w] | d[2 * w + 1] << 8); };
    auto mix = [&](uint64_t v) { trace = (trace ^ v) * 1099511628211ull; };

    // one edge; returns 1 on a rising clk_74a, 2 on a rising clk
    auto edge = [&]() -> int {
        if (ta < tf) {
            t->clk_74a = !t->clk_74a; ta += HA; t->eval();
            return t->clk_74a ? 1 : 0;
        }
        t->clk = !t->clk; tf += HF; t->eval();
        if (!t->clk) return 0;
        if (want) {
            mix((uint64_t)t->wr_req | (uint64_t)t->wr_addr << 1 | (uint64_t)t->wr_din << 26 | (uint64_t)t->dl_wr << 42
                | (uint64_t)t->rom_loaded << 43);
            if (t->dl_wr) mix((uint64_t)t->dl_addr | (uint64_t)t->dl_data << 25);
            if (t->wr_req && !wr_q) wr_n++;
            wr_q = t->wr_req;
            if (t->dl_wr) {
                size_t w = t->dl_addr;
                if (next >= words || w != place(next) || t->dl_data != word(*want, w)) {
                    if (bad_dl++ < 8) fprintf(stderr, "    snoop %07zx = %04x (word %zu expected next)\n", 2 * w, t->dl_data, next);
                }
                next++;
                sum = (sum << 1 | sum >> 31) + t->dl_data;
            }
            if (first && t->rom_loaded && next < words) early = true;
        }
        return 2;
    };
    auto until = [&](int what, long n) { while (n) if (edge() == what) n--; };

    t->rst = 1; until(2, 20); t->rst = 0;
    while (!t->mem_ready) edge();

    int fails = 0;
    for (int a = 1; a < argc; a += 2) {
        std::vector<uint8_t> file = load(argv[a]), exp = load(argv[a + 1]);
        if (file.size() != exp.size()) { fprintf(stderr, "%s and %s differ in size\n", argv[a], argv[a + 1]); return 2; }
        size_t size = file.size();
        want = &exp; words = size / 2; next = 0; bad_dl = 0; wr_n = 0; sum = 0; early = false;
        t->allcomplete = 0; until(2, 4);
        for (size_t i = 0; i < size; i += 4) {
            t->bridge_addr = i;
            t->bridge_wr_data = file[i] << 24 | file[i + 1] << 16 | file[i + 2] << 8 | file[i + 3];
            t->bridge_wr = 1; until(1, 1);
            t->bridge_wr = 0; until(1, 69 + rand() % 11);
            if (!((i + 4) % 0x100000))
                fprintf(stderr, "%zu of %zu MB of %s\n", (i + 4) >> 20, size >> 20, argv[a]);
        }
        t->allcomplete = 1;
        // the loader's own read-back, if any, then quiet; on the first load the
        // clocks until rom_loaded say how long a game's start waits for it
        long waited = 0, to_loaded = -1;
        while ((next < words || t->ldr_rd_req || (first && !t->rom_loaded)) && waited < 40000000) {
            if (edge() == 2) { waited++; if (t->rom_loaded && to_loaded < 0) to_loaded = waited; }
        }
        until(2, 4000);
        bool loaded = t->rom_loaded;
        size_t snooped = next;

        size_t diff = 0;
        for (size_t w = 0; w < words; w += 4) {
            t->rd_addr = w; t->rd_req = 1;
            while (!(edge() == 2 && t->rd_ack)) {}
            uint64_t d = t->rd_dout;
            t->rd_req = 0; until(2, 2);
            for (int b = 0; b < 8; b++)
                if ((uint8_t)(d >> 8 * b) != exp[2 * w + b] && diff++ < 8)
                    fprintf(stderr, "    SDRAM %07zx = %02x, not %02x\n", 2 * w + b, (uint8_t)(d >> 8 * b), exp[2 * w + b]);
        }
        uint32_t ws = 0;
        for (size_t w = 0; w < words; w++) ws = (ws << 1 | ws >> 31) + word(exp, place(w));
        bool ok = sum == ws && snooped == words && !bad_dl && wr_n == words && !diff && loaded && !early
                  && !t->overflow && !t->violations;
        printf("%s %s: %zu words written of %zu, %zu snooped, %zu snooped wrong or out of order, %zu bytes of SDRAM not %s's, "
               "rom_loaded %s, overflow %d, SDRAM violations %u, sum %08x of %08x\n",
               ok ? "PASS" : "FAIL", argv[a], wr_n, words, snooped, bad_dl, diff, argv[a + 1],
               early ? "EARLY" : loaded ? "after the last word" : "NEVER", t->overflow, t->violations, sum, ws);
        if (to_loaded >= 0) printf("    rom_loaded %ld clocks (%.1f ms) after the last bridge word\n", to_loaded, to_loaded / 96000.0);
        fflush(stdout);
        fails += !ok;
        first = false;
        want = nullptr;
    }
    printf("trace %016llx\n", (unsigned long long)trace);
    delete t;
    return fails ? 1 : 0;
}
