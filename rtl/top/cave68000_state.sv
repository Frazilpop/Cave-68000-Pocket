// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — save states for the board
//
// The board is saved at a clean point in vertical blank and loaded into a
// running board, and from the clock each lets go the two are the same.
//
// THE CLEAN POINT. When vblank rises, the 68000 is let run to the sprite
// page's swap (the 013's register 0x08, written in the vblank handler; on
// the Z80 boards the vblank rise itself); if the draw
// before the swap had finished (swap_clean), no 68000 write landed in the
// bank that draw read since it began (bank_dirty) and no coin or service
// pulse runs, the 68000 is parked at its next instruction boundary, before
// the game writes its next list into that bank. Then the sound is let run
// to its quiet point between samples, and on that clock the board freezes:
// the 68000's phases, its IRQ latches, the sound's time, the sprite draws.
// N, the clk_cpu clocks since the vblank rise, is kept. Then the 68000 is
// read and put back by itself while the board stands (THE 68000, below).
// The swap's clear runs on and is waited for. The page on screen then holds the list of the
// bank the last draw read, with the registers it read (drawn_*); the other
// page is clear. If vblank falls before the point, the park is let go and
// the next frame tries; after 120 frames the save is an error. After 30
// tries a frame whose drawn bank was written qualifies as well: Air Gallet
// in play writes the sprite bank register twice a frame and rewrites the
// bank on screen after its draw, so an exact frame may be a second or more
// away. A load then redraws that bank as it now is, and its first picture
// shows the sprites as the next draw would; nothing after it differs.
//
// LETTING GO, a save's and a load's alike: at the next vblank rise (the
// settle point S) the board's read caches are emptied and the SDRAM asked
// for a refresh (ss_settle), so the memories behind the board are the same
// in both runs; then N clocks later, freeze and park go down together.
//
// A LOAD starts by itself: words 0 to 15 written while running are the
// header, and if words 0 to 11 match this board and its ROM the board
// stops at word 15 for the rest (ss_loading), the 68000 held in its reset
// and Main's bus logic, the 93C46 and the sound chips reset (ss_sysrst),
// then every word is written to its place. ss_go then puts the 68000 back
// (THE 68000), draws the page on screen again from the saved bank and
// registers into a cleared page, clears the other, and lets go as above.
//
// THE 68000. Its registers are read and written by code the engine feeds
// it (ss_feed: the engine answers its bus cycles and the board sees none),
// not by a port on fx68k's register file, which cost about 950 ALMs. Its
// PC, SR, exception latches, clock phase and held data input are read off
// fx68k's small ports at the freeze, and SSP off its own wires. The 68000
// is then reset there (ssKill drops the one register write the microword
// latched at the boundary would make after it), its reset vectors answered
// with that SSP and the code at FEED_SAVE:
//     MOVEM.L D0-D7/A0-A6,$200.L   MOVE USP,A0   MOVE.L A0,$23C.L
// whose writes the engine takes into r68 (17 x 32: D0-D7, A0-A6, USP, SSP,
// the file's order), and which runs on into the code at FEED_LOAD:
//     MOVEA.L $23C.L,A0   MOVE A0,USP   MOVEM.L $200.L,D0-D7/A0-A6
//     JMP <the instruction's address>.L
// whose reads r68 answers. A load does the same from FEED_LOAD with r68
// written from the file. From the JMP's dispatch on, both are as Mille
// Miglia's and Genesis's engines: parked at the dispatch, its SR and
// exception latches set, run to the saved boundary, parked, the rest
// loaded. So the run that saved has its 68000 put back exactly as the run
// that loads it does.
//
// THE WINDOW. ss_addr is a word of the file (its byte offset / 2). ss_rd
// puts that word on ss_do within SS_CLOCKS clocks, ss_wr writes ss_di
// there; one at a time, SS_CLOCKS apart at the fastest. ss_save asks for a
// clean point; ss_status says 0 running, 1 busy, 2 ok (frozen, or a load
// restored and waiting to let go), 3 error. ss_go ends a save's read-out,
// or a load's writes.
//
// THE FILE (byte offsets; big-endian words; memories in the 68000's order):
//   00000 header              00040 the board's words   00080 the 68000
//   00100 the 17 layer and sprite registers (Main's capture order)
//   00140 Main's control words 0-10, 64 bits each, high word first
//   00200 the 93C46's state   00300 its 64 words        00400 the sound
//   08000 / 10000 / 18000 the three layers' 038 windows (32 KB each)
//   20000 sprite RAM          30000 work RAM            40000 palette
// Every RAM is read and written at its 68000 address with ordinary bus
// cycles through Main's own decode (ss_bus), so no RAM array is touched.
//
// THE Z80 BOARD (BITSTREAM 2: Air Gallet, Sailor Moon). Its sound is
// SoundZ80's port, file words 0200-2fff (bytes 00400-05fff: the OKIs, the
// YM2151, the Z80's registers, the board's words and FIFO, its 8 KB of
// RAM). Once the 68000 is parked the Z80 is asked to park too (ss_parkz),
// and the freeze waits for it as for the chips (snd_quiet). After the
// 68000 is put back, so is the Z80 (z_go, z_save; z_done), a save's from
// where it stands and a load's from its reset. Sailor Moon's layers are
// whole 038 windows, their scratchpads real RAM; its four RAM words
// (110000, 410000, 510000, 908000) go through the bus at file words
// 00d0-00d3, and its tile bank, the 2 ms IRQ and its count are board
// words 7 and 8 (sm_*).
//
// THE OTHER Z80 BOARD (BITSTREAM 3: Power Instinct 2, Gogetsuji Legends).
// As the Z80 board, with the sound's port at the same words (the YM2203 for
// the YM2151) and the 2 ms IRQ in board words 7 and 8; its fourth layer's
// three registers follow the seventeen (words 0091-0093), and its file is
// 0x60000 long: the palette's slot is 32 KB (the RAM 20 KB of it), then
//   48000 the fourth layer's window (32 KB; MAME's layer 2)
//   50000 the second sprite RAM (a10000, 64 KB)

`default_nettype none

module cave68000_state #(
    parameter [15:0] BITSTREAM   = 16'd0,     // 0 main, 1 DonPachi's, 2 the Z80's, 3 Power Instinct 2's
    parameter [15:0] CORE_VER_HI = 16'h0101,
    parameter [15:0] CORE_VER_LO = 16'h0200
)(
    input  wire         clk,            // clk_cpu
    input  wire         clk_sys,        // clk, for the loader's stream
    input  wire         rst,            // power-up's, and until the ROM is in
    input  wire [3:0]   game,

    // ---- the window
    input  wire         ss_save,
    input  wire         ss_go,
    output wire [1:0]   ss_status,
    output wire         ss_loading,
    output reg          ss_refused,
    input  wire [17:0]  ss_addr,
    input  wire         ss_rd,
    output reg  [15:0]  ss_do,
    input  wire         ss_wr,
    input  wire [15:0]  ss_di,

    // ---- the ROM image as it loads (clk_sys), for the header's sum
    input  wire         dl_wr,
    input  wire [15:0]  dl_data,

    // ---- the raster, as Main sees it
    input  wire         vbl_rise,
    input  wire         vbl_fall,

    // ---- the 68000
    output reg          ss_park68,
    output reg          ss_parkdisp68,
    output reg          ss_rst68,
    output reg          ss_run68,
    input  wire         fx_atstart,
    input  wire         fx_atdisp,
    input  wire         fx_busidle,
    input  wire [9:0]   fx_uaddr,
    input  wire [31:0]  fx_ssp,
    input  wire [31:0]  fx_pc,
    input  wire [15:0]  fx_sr,
    input  wire [15:0]  fx_misc,
    input  wire [15:0]  fx_grpdisp,
    input  wire [15:0]  fx_clk,
    input  wire [1:0]   fx_phase,
    input  wire [15:0]  fx_hold,          // the 68000's data input, held under the freeze
    output reg          fx_kill,
    output reg          fx_srwe, fx_miscwe, fx_grpwe, fx_clkwe, fx_phasewe,
    output reg  [15:0]  fx_srd, fx_miscd, fx_grpd, fx_clkd,
    output reg  [1:0]   fx_phased,
    output reg          fx_holdwe,
    output reg  [15:0]  fx_holdd,
    output reg          ss_feed,          // the engine answers the 68000's cycles
    output reg  [15:0]  feed_d,
    output reg          feed_dtack,
    input  wire         cpu_raw_as,       // the 68000's own strobes and data out
    input  wire         cpu_raw_ds,
    input  wire [15:0]  cpu_dout,
    input  wire         cpu_as,
    input  wire [2:0]   cpu_ipl,
    input  wire [22:0]  cpu_addr,         // the bus as it goes out
    input  wire         cpu_rw,
    input  wire         bus_busy,         // a program ROM or EEPROM read under way

    // ---- what is held
    output reg          ss_freeze,
    output reg          ss_sysrst,
    output reg          ss_settle,        // one clock: the settle point S

    // ---- the sprites
    input  wire         swap,             // Main's swap (the 013's register 0x08, or vblank's rise)
    input  wire         swap_clean,       // the draw before it had finished
    input  wire         fb_idle,          // no draw, no clear, no frame buffer write
    input  wire         write_page,
    input  wire [1:0]   drawn_bank,
    input  wire [8:0]   drawn_ox,
    input  wire [8:0]   drawn_oy,
    input  wire         drawn_fixed,
    input  wire         drawn_hflip,
    input  wire         pulses,           // a coin or service pulse running
    output reg          ss_swap,          // a swap, as the game's
    output reg          ss_draw,          // a draw start
    output reg          ss_redraw,        // the draw reads these registers:
    output reg  [1:0]   rd_bank,
    output reg  [8:0]   rd_ox,
    output reg  [8:0]   rd_oy,
    output reg          rd_fixed,
    output reg          rd_hflip,

    // ---- the bus, as the 68000 drives it (word cycles)
    output wire         ss_bus,
    output reg          ss_as,
    output reg  [22:0]  ss_a,
    output reg  [15:0]  ss_d,
    output reg          ss_rw,
    input  wire [15:0]  bus_q,
    input  wire         bus_dtack,

    // ---- Main's registers and control words, the 93C46's state
    input  wire [319:0] regs_q,         // (words 17-19 Power Instinct 2's)
    output wire         regs_we,
    output wire [4:0]   regs_a,
    output wire [15:0]  regs_d,
    input  wire [703:0] ctl_q,
    output reg          ctl_we,
    output reg  [3:0]   ctl_a,
    output reg  [63:0]  ctl_d,
    input  wire [63:0]  eec_q,
    output reg          eec_we,
    output reg  [63:0]  eec_d,

    // ---- the 93C46's store, its board side
    output wire         ee_own,
    output reg          ee_rd,
    output reg          ee_wr,
    output wire [6:0]   ee_a,
    output wire [15:0]  ee_d,
    input  wire [15:0]  ee_q,
    input  wire         ee_wait_n,
    input  wire         ee_valid,

    // ---- the sound (main and DonPachi: snd_a[8:0])
    input  wire         snd_quiet,
    output wire         snd_own,
    output wire [13:0]  snd_a,
    output wire         snd_we,
    output wire [15:0]  snd_d,
    input  wire [15:0]  snd_q,

    // ---- the Z80 board: its Z80 parked and put back; Sailor Moon's words
    output wire         ss_parkz,
    output reg          z_go,
    output reg          z_save,
    input  wire         z_done,
    input  wire [17:0]  sm_q,           // {tile bank, the 2 ms IRQ, its count}
    output wire [1:0]   sm_we,          // board word 7, 8 (data regs_d)

    // ---- for the harness: the bus cycles that found no DTACK
    output reg  [15:0]  dbg_nodtack
);

    localparam int      SS_CLOCKS  = 13;
    localparam          Z80        = BITSTREAM >= 16'd2;     // a Z80 sound board
    localparam          PWR        = BITSTREAM == 16'd3;
    localparam [17:0]   LAST       = PWR ? 18'h2FFFF : 18'h27FFF;    // the file's last word
    localparam [31:0]   SS_START_PC = 32'd2;
    localparam [31:0]   SS_STOP_PC  = 32'd6;
    localparam [9:0]    SS_STOP_UA  = 10'h3A2;
    localparam [15:0]   FEED_SAVE   = 16'h0100;      // the code's byte addresses
    localparam [15:0]   FEED_LOAD   = 16'h0110;
    localparam [19:0]   N_MAX       = 20'd80000;     // the freeze no later than this after the rise

    // ================================================================ the ROM's sum
    /* verilator lint_off PROCASSINIT */
    logic [31:0] rom_words = '0, rom_sum = '0;
    logic [31:0] frames = '0;
    /* verilator lint_on PROCASSINIT */
    always_ff @(posedge clk_sys)
        if (dl_wr) begin
            rom_words <= rom_words + 32'd1;
            rom_sum   <= {rom_sum[30:0], rom_sum[31]} + {16'd0, dl_data};
        end
    always_ff @(posedge clk)
        if (vbl_rise) frames <= frames + 32'd1;

    // ================================================================ the count from vblank
    logic [19:0] vcount;
    always_ff @(posedge clk)
        if (vbl_rise) vcount <= '0;
        else if (vcount != 20'hFFFFF) vcount <= vcount + 20'd1;

    // ================================================================ the families
    // the 68000's word address of each region, and how many words of its
    // file slot it fills (the rest reads 0)
    localparam [22:0] A_L3 = 23'h400000, A_XSPR = 23'h508000;     // 800000 a10000 (Power Instinct 2)
    logic [22:0] a_l0, a_l1, a_l2, a_spr, a_wram, a_pal;
    logic [15:0] n_l0, n_l1, n_l2, n_pal;
    wire         gsm = game == 4'd9 || game == 4'd10;    // Air Gallet, Sailor Moon
    wire         gpw = PWR && (game == 4'd7 || game == 4'd8);    // Power Instinct 2, Gogetsuji Legends
    always_comb begin
        a_l0 = 23'h280000; a_l1 = 23'h300000; a_l2 = 23'h380000;     // 500000 600000 700000
        n_l0 = 16'h4000;   n_l1 = 16'h4000;   n_l2 = 16'h4000;
        a_spr = 23'h200000; a_wram = 23'h080000;                      // 400000 100000
        a_pal = 23'h600000; n_pal = 16'h8000;                         // c00000
        case (game)
            4'd9, 4'd10: begin                 // agallet, sailormn
                a_l0 = 23'h400000; a_l1 = 23'h440000; a_l2 = 23'h480000; // 800000 880000 900000
                a_spr = 23'h280000;                                   // 500000
                a_pal = 23'h200000;                                   // 400000
            end
            4'd7, 4'd8: begin                  // pwrinst2, plegends
                a_l0 = 23'h440000; a_l1 = 23'h480000; a_l2 = 23'h4C0000; // 880000 900000 980000
                n_l2 = 16'h2000;               // the 8x8 map alone
                a_spr = 23'h500000; a_wram = 23'h200000;              // a00000 400000
                a_pal = 23'h780000; n_pal = 16'h2800;                 // f00000, 20 KB
            end
            4'd0: begin                        // feversos
                n_l2 = 16'h0;
                a_pal = 23'h384000; n_pal = 16'h0800;                 // 708000, 4 KB
            end
            4'd1: n_l2 = 16'h2000;             // ddonpach: layer 2 the 8x8 map, 16 KB
            4'd2: begin                        // donpachi
                a_l0 = 23'h180000; a_l1 = 23'h100000; a_l2 = 23'h200000; // 300000 200000 400000
                n_l2 = 16'h2000;
                a_spr = 23'h280000;                                   // 500000
                a_pal = 23'h504000; n_pal = 16'h0800;                 // a08000, 4 KB
            end
            4'd4: begin                        // uopoko: one layer
                n_l1 = 16'h0; n_l2 = 16'h0;
                a_pal = 23'h400000;                                   // 800000
            end
            4'd5: a_wram = 23'h100000;         // guwange: 200000
            default: ;                         // esprade, gaia (and theroes)
        endcase
    end

    // ================================================================ where a word is
    logic [17:0] e_a;
    wire [17:0] ea = e_a;
    wire in_hdr  = ea < 18'h20;
    wire in_brd  = ea >= 18'h20  && ea < 18'h40;
    wire in_68k  = ea >= 18'h40  && ea < 18'h80;
    wire in_regs = ea >= 18'h80  && ea < (PWR ? 18'h94 : 18'h91);
    wire in_ctl  = ea >= 18'hA0  && ea < 18'hCC;
    wire in_eec  = ea >= 18'h100 && ea < 18'h104;
    wire in_ees  = ea >= 18'h180 && ea < 18'h1C0;
    wire in_snd  = ea >= 18'h200 && ea < (Z80 ? 18'h3000 : 18'h400);
    wire in_smw  = gsm && ea >= 18'hD0 && ea < 18'hD4;    // Sailor Moon's RAM words
    wire in_l0   = ea >= 18'h4000  && ea < 18'h8000;
    wire in_l1   = ea >= 18'h8000  && ea < 18'hC000;
    wire in_l2   = ea >= 18'hC000  && ea < 18'h10000;
    wire in_spr  = ea >= 18'h10000 && ea < 18'h18000;
    wire in_wram = ea >= 18'h18000 && ea < 18'h20000;
    wire in_pal  = ea >= 18'h20000 && ea < (PWR ? 18'h24000 : 18'h28000);
    wire in_l3   = PWR && ea >= 18'h24000 && ea < 18'h28000;
    wire in_xspr = PWR && ea >= 18'h28000 && ea <= LAST;
    wire [15:0] off  = {1'b0, ea[14:0]};               // within a 32K-word slot
    wire [15:0] offl = {2'b0, ea[13:0]};               // within a layer's 16K-word slot
    wire [17:0] o_brd = ea - 18'h20, o_68k = ea - 18'h40, o_regs = ea - 18'h80, o_ctl = ea - 18'hA0;

    // A layer's 038 window, 32 KB: its 16x16 VRAM and line RAM below 0x1800
    // and its 8x8 VRAM from 0x4000. Between them is the 038's scratchpad,
    // which Main keeps as one open-bus word (among its control words, saved
    // there); it reads 0, so it is left out here. A layer on the 8x8 map
    // alone (ddonpach's and donpachi's layer 2) is 16 KB of 8x8 VRAM.
    wire scratch = !gsm && !gpw && offl >= 16'h0C00 && offl < 16'h2000;
    logic        e_bus;
    logic [22:0] e_bus_a;
    always_comb begin
        e_bus = 1'b0;
        e_bus_a = '0;
        if      (in_l0 && offl < n_l0 && !scratch) begin e_bus = 1'b1; e_bus_a = a_l0 + 23'(offl); end
        else if (in_l1 && offl < n_l1 && !scratch) begin e_bus = 1'b1; e_bus_a = a_l1 + 23'(offl); end
        else if (in_l2 && offl < n_l2 && (n_l2 != 16'h4000 || !scratch))
                                                   begin e_bus = 1'b1; e_bus_a = a_l2 + 23'(offl); end
        else if (in_spr)                 begin e_bus = 1'b1; e_bus_a = a_spr  + 23'(off); end
        else if (in_wram)                begin e_bus = 1'b1; e_bus_a = a_wram + 23'(off); end
        else if (in_pal  && off < n_pal) begin e_bus = 1'b1; e_bus_a = a_pal  + 23'(off); end
        else if (in_l3)                  begin e_bus = 1'b1; e_bus_a = A_L3   + 23'(offl); end
        else if (in_xspr)                begin e_bus = 1'b1; e_bus_a = A_XSPR + 23'(off); end
        else if (in_smw) begin
            e_bus = 1'b1;
            case (ea[1:0])
                2'd0: e_bus_a = 23'h088000;    // 110000
                2'd1: e_bus_a = 23'h208000;    // 410000
                2'd2: e_bus_a = 23'h288000;    // 510000
                default: e_bus_a = 23'h484000; // 908000
            endcase
        end
    end

    // ================================================================ a word at a time
    logic        rd_busy, wr_busy;
    logic [4:0]  e_cnt;
    logic [15:0] e_wd;

    // ---- bus cycles: the address two clocks ahead of AS (as the 68000's:
    // pocket_sram reads the address off the bus a clock before the strobe and
    // takes the word three clocks after it reached the pins), AS with both
    // strobes, DTACK, two clocks, AS off
    typedef enum logic [2:0] { B_IDLE, B_ADDR, B_AS, B_HOLD, B_END } bst_t;
    bst_t        b_st;
    logic [2:0]  b_cnt;
    logic [15:0] b_q;
    assign ss_bus = (b_st != B_IDLE);
    always_ff @(posedge clk) begin
        if (rst) begin
            b_st <= B_IDLE; ss_as <= 1'b0; dbg_nodtack <= '0;
        end else begin
            case (b_st)
                B_IDLE: ;
                B_ADDR: begin
                    b_cnt <= b_cnt + 3'd1;
                    if (b_cnt == 3'd1) begin ss_as <= 1'b1; b_cnt <= '0; b_st <= B_AS; end
                end
                B_AS: begin
                    b_cnt <= b_cnt + 3'd1;
                    if (bus_dtack) begin b_cnt <= '0; b_st <= B_HOLD; end
                    else if (b_cnt == 3'd5) begin
                        // nothing answered: no RAM there
                        b_q <= 16'h0000; ss_as <= 1'b0; b_cnt <= '0; b_st <= B_END;
                        dbg_nodtack <= dbg_nodtack + 16'd1;
                    end
                end
                B_HOLD: begin
                    b_cnt <= b_cnt + 3'd1;
                    if (b_cnt == 3'd1) begin b_q <= bus_q; ss_as <= 1'b0; b_cnt <= '0; b_st <= B_END; end
                end
                B_END: begin
                    b_cnt <= b_cnt + 3'd1;
                    if (!bus_dtack || b_cnt == 3'd3) b_st <= B_IDLE;
                end
                default: b_st <= B_IDLE;
            endcase
            if ((rd_busy | wr_busy) && e_cnt == 5'd0 && e_bus && b_st == B_IDLE) begin
                ss_a  <= e_bus_a;
                ss_rw <= rd_busy;
                ss_d  <= e_wd;
                b_cnt <= '0;
                b_st  <= B_ADDR;
            end
        end
    end

    // ---- the 93C46's store: rd held to valid, wr held to wait_n
    logic        ee_busy;
    logic [15:0] ee_qr;
    logic [5:0]  ee_t;
    assign ee_own = ee_busy;
    assign ee_a   = {ea[5:0], 1'b0};
    assign ee_d   = e_wd;
    always_ff @(posedge clk) begin
        if (rst) begin
            ee_busy <= 1'b0; ee_rd <= 1'b0; ee_wr <= 1'b0;
        end else begin
            if ((rd_busy | wr_busy) && e_cnt == 5'd0 && in_ees && !ee_busy) begin
                ee_busy <= 1'b1; ee_rd <= rd_busy; ee_wr <= wr_busy; ee_t <= '0;
            end else if (ee_busy) begin
                ee_t <= ee_t + 6'd1;
                if (ee_rd && ee_valid) begin ee_qr <= ee_q; ee_rd <= 1'b0; end
                if (ee_wr && ee_wait_n) ee_wr <= 1'b0;
                if ((!ee_rd && !ee_wr) || &ee_t) begin ee_busy <= 1'b0; ee_rd <= 1'b0; ee_wr <= 1'b0; end
            end
        end
    end

    // ---- registers, sound, the 68000's port
    assign regs_a  = o_regs[4:0];
    assign regs_d  = e_wd;
    assign regs_we = wr_busy && in_regs && e_cnt == 5'd0;
    assign sm_we   = {2{wr_busy && in_brd && e_cnt == 5'd0 && (gsm || gpw)}} &
                     {o_brd[4:0] == 5'd8, o_brd[4:0] == 5'd7};

    assign snd_a  = ea[13:0];                          // (main and DonPachi: ea - 0x200 in bits 8-0)
    assign snd_d  = e_wd;
    assign snd_we = wr_busy && in_snd && e_cnt == 5'd0;

    // ---- the 68000's registers (THE 68000, above): 17 x 32 bits, a block
    // RAM, written by a load's file (a register's high word staged), by the
    // code's writes (a long's first word staged, whichever half it is) and
    // with SSP at a save's freeze; read by the file and by the code
    logic [15:0] st_reghi, f_first;
    logic        f_half;
    logic [31:0] r68 [0:16];
    logic [31:0] r68q;
    logic        r68_we;
    logic [4:0]  r68_wa, r68_ra;
    logic [31:0] r68_wd;
    logic        f_we, ssp_we;           // (f_we: the second half of a long, this clock)
    logic [31:0] ss_vec_pc;
    logic        feed_save;
    always_comb begin
        r68_we = 1'b0; r68_wa = o_68k[5:1]; r68_wd = {st_reghi, e_wd};
        if (wr_busy && in_68k && e_cnt == 5'd0 && o_68k < 18'h22 && o_68k[0]) r68_we = 1'b1;
        if (f_we)   begin r68_we = 1'b1; r68_wa = cpu_addr[5:1];
                          r68_wd = cpu_addr[0] ? {f_first, cpu_dout} : {cpu_dout, f_first}; end
        if (ssp_we) begin r68_we = 1'b1; r68_wa = 5'd16;         r68_wd = fx_ssp; end
        r68_ra = !ss_feed ? o_68k[5:1] : cpu_addr[22:2] == 21'd0 ? 5'd16 : cpu_addr[5:1];
    end
    always_ff @(posedge clk) begin
        if (r68_we) r68[r68_wa] <= r68_wd;
        r68q <= r68[r68_ra];
    end

    // ---- the code fed to the 68000: word addresses 0-3 the reset vectors,
    // 0x80-0x92 the code, 0x100-0x11F the registers (r68)
    logic [15:0] f_word;
    always_comb begin
        f_word = 16'h0000;
        if (cpu_addr[22:2] == 21'd0)
            case (cpu_addr[1:0])
                2'd0: f_word = r68q[31:16];                     // SSP
                2'd1: f_word = r68q[15:0];
                2'd2: f_word = 16'h0000;
                2'd3: f_word = feed_save ? FEED_SAVE : FEED_LOAD;
            endcase
        else if (cpu_addr[22:8] == 15'd1)                      // 0x100-0x1FF
            f_word = cpu_addr[0] ? r68q[15:0] : r68q[31:16];
        else if (cpu_addr[22:7] == 16'd1)                      // 0x80-0xFF
            case (cpu_addr[4:0])
                5'h00: f_word = 16'h48F9;   // MOVEM.L D0-D7/A0-A6,$200.L
                5'h01: f_word = 16'h7FFF;
                5'h02: f_word = 16'h0000;
                5'h03: f_word = 16'h0200;
                5'h04: f_word = 16'h4E68;   // MOVE USP,A0
                5'h05: f_word = 16'h23C8;   // MOVE.L A0,$23C.L
                5'h06: f_word = 16'h0000;
                5'h07: f_word = 16'h023C;
                5'h08: f_word = 16'h2079;   // MOVEA.L $23C.L,A0
                5'h09: f_word = 16'h0000;
                5'h0A: f_word = 16'h023C;
                5'h0B: f_word = 16'h4E60;   // MOVE A0,USP
                5'h0C: f_word = 16'h4CF9;   // MOVEM.L $200.L,D0-D7/A0-A6
                5'h0D: f_word = 16'h7FFF;
                5'h0E: f_word = 16'h0000;
                5'h0F: f_word = 16'h0200;
                5'h10: f_word = 16'h4EF9;   // JMP <the instruction>.L
                5'h11: f_word = ss_vec_pc[31:16];
                5'h12: f_word = ss_vec_pc[15:0];
                default: ;
            endcase
    end
    // a cycle: the word two clocks after AS (the RAM's read, then this
    // register), DTACK a clock later; a write is taken when its strobe comes
    logic [2:0] f_cnt;
    logic       f_last;                 // the JMP's last word read
    always_comb f_we = ss_feed && cpu_raw_as && f_cnt >= 3'd3 && !feed_dtack && !cpu_rw &&
                       cpu_raw_ds && f_half;
    always_ff @(posedge clk) begin
        feed_d <= f_word;
        if (!ss_feed) f_half <= 1'b0;
        if (!ss_feed || !cpu_raw_as) begin
            f_cnt <= '0; feed_dtack <= 1'b0;
        end else begin
            if (f_cnt != 3'd7) f_cnt <= f_cnt + 3'd1;
            if (f_cnt >= 3'd3 && !feed_dtack && (cpu_rw || cpu_raw_ds)) begin
                feed_dtack <= 1'b1;
                if (!cpu_rw) begin
                    f_half <= ~f_half;
                    if (!f_half) f_first <= cpu_dout;
                end
            end
        end
    end

    // Main's control word 10 carries, besides the IRQs and the EEPROM's
    // pins, the bus's latches (the last read's data, DTACK, the program ROM
    // response) and the vblank tracker: the first are written before the
    // 68000 can read them and the second follows the raster, so neither is
    // state. They go in the file as 0 (and a load's 0 is gone within a clock).
    localparam [63:0] CTL10_MASK = 64'hFFFE_0000_E000_0FF0;
    wire [703:0] ctl_qm = {ctl_q[703:640] & CTL10_MASK, ctl_q[639:0]};

    // ================================================================ staging
    logic [19:0] sv_n;
    logic        sv_wpage, sv_stop;
    logic [1:0]  sv_phase, sv_bank;
    logic [8:0]  sv_ox, sv_oy;
    logic [15:0] sv_hold;
    logic        sv_fixed, sv_hflip;
    logic [31:0] st_pc;
    logic [15:0] st_sr, st_misc, st_grpd, st_clk;
    logic [47:0] stage;                                // a 64-bit word's first three

    // ================================================================ the header
    logic [15:0] hdr_word;
    always_comb
        case (ea[4:0])
            5'd0:  hdr_word = 16'h4336;                 // "C68S"
            5'd1:  hdr_word = 16'h3853;
            5'd2:  hdr_word = 16'h0001;                 // the format's version
            5'd3:  hdr_word = {12'd0, game};
            5'd4:  hdr_word = PWR ? 16'h0006 : 16'h0005; // its size, 0x50000 (0x60000)
            5'd5:  hdr_word = 16'h0000;
            5'd6:  hdr_word = rom_words[31:16];
            5'd7:  hdr_word = rom_words[15:0];
            5'd8:  hdr_word = rom_sum[31:16];
            5'd9:  hdr_word = rom_sum[15:0];
            5'd10: hdr_word = BITSTREAM;
            5'd11: hdr_word = 16'h0000;
            5'd12: hdr_word = CORE_VER_HI;              // the core's version: not checked
            5'd13: hdr_word = CORE_VER_LO;
            5'd14: hdr_word = frames[31:16];            // the frame since power-on: not checked
            5'd15: hdr_word = frames[15:0];
            default: hdr_word = 16'h0000;
        endcase
    logic ld_bad;

    // ================================================================ the clean point's conditions
    // the bank the last draw read written by the 68000 since that draw began
    logic bank_dirty;
    wire  cpu_wr_spr = cpu_as && !cpu_rw && !ss_bus &&
                       cpu_addr >= a_spr && cpu_addr < a_spr + 23'h8000 &&
                       cpu_addr[14:13] == drawn_bank;
    always_ff @(posedge clk)
        if (rst || vbl_fall) bank_dirty <= 1'b0;
        else if (cpu_wr_spr) bank_dirty <= 1'b1;

    // (not DTACK: uopoko's EEPROM port at a00000 answers without AS, so it
    // can stand high on an idle bus)
    wire ok68 = ss_park68 & fx_atstart & fx_busidle & ~cpu_as & ~bus_busy;
    wire stopirq = fx_uaddr == SS_STOP_UA &&
                   (fx_misc[1] || cpu_ipl == 3'd7 || cpu_ipl > fx_sr[10:8]);

    // ================================================================ the engine
    typedef enum logic [4:0] {
        E_RUN, E_SEEK, E_ARM, E_QUAL, E_PARK, E_FROZEN, E_WAITS, E_WAITN,
        E_LSTOP, E_LOADING, E_SDUMP, E_R0, E_R1, E_R2, E_R3, E_R4,
        E_D0, E_D1, E_D2, E_D3, E_D4, E_Z0, E_Z1
    } est_t;
    est_t st;

    logic        err, retry, s_seen, loaded;
    logic [6:0]  tries;
    logic [7:0]  cnt;
    logic [21:0] wait_t;
    logic        fb_idle_r;
    always_ff @(posedge clk) fb_idle_r <= fb_idle;

    wire ready = st == E_FROZEN && cnt > 8'd6 && fb_idle_r;
    assign ss_status  = err ? 2'd3 : st == E_RUN ? 2'd0 : (ready || st == E_WAITS || st == E_WAITN) ? 2'd2 : 2'd1;
    assign ss_loading = loaded || (st >= E_LSTOP && !feed_save);
    assign snd_own    = st == E_FROZEN || st == E_LOADING || (st >= E_WAITS && st != E_RUN);
    assign ss_parkz   = Z80 && st == E_PARK && ok68 && !stopirq && !retry;

    always_ff @(posedge clk) begin
        // pulses
        fx_srwe <= 1'b0; fx_miscwe <= 1'b0; fx_grpwe <= 1'b0; fx_clkwe <= 1'b0; fx_phasewe <= 1'b0;
        fx_holdwe <= 1'b0; fx_kill <= 1'b0; ssp_we <= 1'b0;
        ctl_we <= 1'b0; eec_we <= 1'b0; ss_settle <= 1'b0; ss_swap <= 1'b0; ss_draw <= 1'b0;
        z_go <= 1'b0;

        // ---- a word at a time
        if (ss_rd && ready) begin
            rd_busy <= 1'b1; e_a <= ss_addr; e_cnt <= '0;
            if (rd_busy || wr_busy) err <= 1'b1;
        end else if (ss_wr && ((st == E_RUN && ss_addr < 18'd16) || st == E_LOADING)) begin
            wr_busy <= 1'b1; e_a <= ss_addr; e_wd <= ss_di; e_cnt <= '0;
            if (rd_busy || wr_busy) err <= 1'b1;
        end else if (rd_busy | wr_busy) begin
            e_cnt <= e_cnt + 5'd1;
            if (e_cnt == 5'(SS_CLOCKS - 2)) begin
                rd_busy <= 1'b0; wr_busy <= 1'b0;
                if (b_st != B_IDLE || ee_busy) err <= 1'b1;      // a word too slow
            end
        end

        // ---- what a read gives
        if (rd_busy && e_cnt == 5'(SS_CLOCKS - 3)) begin
            ss_do <= 16'h0000;
            if (in_hdr) ss_do <= hdr_word;
            if (in_brd) case (o_brd[4:0])
                5'd0: ss_do <= {12'd0, sv_n[19:16]};
                5'd1: ss_do <= sv_n[15:0];
                5'd2: ss_do <= {13'd0, sv_phase, write_page};
                5'd3: ss_do <= {12'd0, drawn_fixed, drawn_hflip, drawn_bank};
                5'd4: ss_do <= {7'd0, drawn_ox};
                5'd5: ss_do <= {7'd0, drawn_oy};
                5'd6: ss_do <= sv_hold;
                5'd7: ss_do <= gsm || gpw ? {14'd0, sm_q[17:16]} : 16'h0000;
                5'd8: ss_do <= gsm || gpw ? sm_q[15:0] : 16'h0000;
                default: ;
            endcase
            if (in_68k) begin
                if (o_68k < 18'h22) ss_do <= o_68k[0] ? r68q[15:0] : r68q[31:16];
                else case (o_68k[5:0])
                    6'h22: ss_do <= st_pc[31:16];
                    6'h23: ss_do <= st_pc[15:0];
                    6'h24: ss_do <= st_sr;
                    6'h25: ss_do <= st_misc;
                    6'h26: ss_do <= st_grpd;
                    6'h27: ss_do <= st_clk;
                    6'h28: ss_do <= {15'd0, sv_stop};
                    6'h29: ss_do <= {6'd0, fx_uaddr};      // (to read, not loaded)
                    default: ;
                endcase
            end
            if (in_regs) ss_do <= regs_q[o_regs[4:0]*16 +: 16];
            if (in_ctl)  ss_do <= ctl_qm[o_ctl[5:2]*64 + (3 - o_ctl[1:0])*16 +: 16];
            if (in_eec)  ss_do <= eec_q[(3 - ea[1:0])*16 +: 16];
            if (in_ees)  ss_do <= ee_qr;
            if (in_snd)  ss_do <= snd_q;
            if (e_bus)   ss_do <= b_q;
        end

        // ---- what a write does
        if (wr_busy && e_cnt == 5'd0) begin
            if (in_hdr && st == E_RUN) begin
                if (ea == 18'd0) begin ld_bad <= (e_wd != hdr_word); ss_refused <= 1'b0; err <= 1'b0; end
                else if (ea < 18'd12) begin if (e_wd != hdr_word) ld_bad <= 1'b1; end
                else if (ea == 18'd15) begin
                    if (!ld_bad) begin
                        // the header fits: the board stops for the state
                        ss_freeze <= 1'b1; ss_rst68 <= 1'b1; ss_sysrst <= 1'b1;
                        ss_park68 <= 1'b0; ss_parkdisp68 <= 1'b0; loaded <= 1'b0;
                        feed_save <= 1'b0;
                        cnt <= '0; st <= E_LSTOP;
                    end else ss_refused <= 1'b1;
                end
            end
            if (in_brd) case (o_brd[4:0])
                5'd0: sv_n[19:16] <= e_wd[3:0];
                5'd1: sv_n[15:0]  <= e_wd;
                5'd2: begin sv_phase <= e_wd[2:1]; sv_wpage <= e_wd[0]; end
                5'd3: begin sv_fixed <= e_wd[3]; sv_hflip <= e_wd[2]; sv_bank <= e_wd[1:0]; end
                5'd4: sv_ox <= e_wd[8:0];
                5'd5: sv_oy <= e_wd[8:0];
                5'd6: sv_hold <= e_wd;
                default: ;
            endcase
            if (in_68k) begin
                if (o_68k < 18'h22 && !o_68k[0]) st_reghi <= e_wd;
                case (o_68k[5:0])
                    6'h22: st_pc[31:16] <= e_wd;
                    6'h23: st_pc[15:0]  <= e_wd;
                    6'h24: st_sr   <= e_wd;
                    6'h25: st_misc <= e_wd;
                    6'h26: st_grpd <= e_wd;
                    6'h27: st_clk  <= e_wd;
                    6'h28: sv_stop <= e_wd[0];
                    default: ;
                endcase
            end
            if (in_ctl) begin
                if (o_ctl[1:0] != 2'd3) stage[(2 - o_ctl[1:0])*16 +: 16] <= e_wd;
                else begin ctl_we <= 1'b1; ctl_a <= o_ctl[5:2]; ctl_d <= {stage, e_wd}; end
            end
            if (in_eec) begin
                if (ea[1:0] != 2'd3) stage[(2 - ea[1:0])*16 +: 16] <= e_wd;
                else begin eec_we <= 1'b1; eec_d <= {stage, e_wd}; end
            end
        end

        // ---- the code: fed until the JMP's last word has been read
        if (ss_feed && cpu_raw_as && feed_dtack && cpu_addr == 23'h92) f_last <= 1'b1;
        if (ss_feed && f_last && !cpu_raw_as) begin
            ss_feed <= 1'b0; f_last <= 1'b0; ss_parkdisp68 <= 1'b1;
        end

        // ---- where it is
        case (st)
        E_RUN:
            if (ss_save) begin
                err <= 1'b0; tries <= '0; loaded <= 1'b0; st <= E_SEEK;
            end

        E_SEEK:
            // (the Z80 boards' swap is the rise itself)
            if (vbl_rise && swap && Z80) begin
                ss_park68 <= 1'b1; retry <= 1'b0; cnt <= '0; st <= E_QUAL;
            end else if (vbl_rise) st <= E_ARM;

        E_ARM:
            // the swap: park at once (the game rewrites the bank soon after),
            // then see whether the frame qualifies
            if (swap) begin ss_park68 <= 1'b1; retry <= 1'b0; cnt <= '0; st <= E_QUAL; end
            else if (vbl_fall) begin
                tries <= tries + 7'd1;
                if (tries == 7'd119) begin err <= 1'b1; st <= E_RUN; end
                else st <= E_SEEK;
            end

        E_QUAL: begin
            cnt <= cnt + 8'd1;
            if (cnt == 8'd3) begin
                if (swap_clean && (!bank_dirty || tries >= 7'd30) && !pulses) st <= E_PARK;
                else begin
                    ss_park68 <= 1'b0;
                    tries <= tries + 7'd1;
                    if (tries == 7'd119) begin err <= 1'b1; st <= E_RUN; end
                    else st <= E_SEEK;
                end
            end
        end

        E_PARK: begin
            // (parked in STOP with an interrupt waiting: a load would take it
            // going round STOP's loop, so let it run an instruction)
            if (retry) begin
                if (!fx_atstart) begin retry <= 1'b0; ss_park68 <= 1'b1; end
            end else if (ok68 && stopirq) begin
                retry <= 1'b1; ss_park68 <= 1'b0;
            end
            if (vbl_fall || vcount >= N_MAX) begin
                // the window has closed: the next frame's
                ss_park68 <= 1'b0; retry <= 1'b0;
                tries <= tries + 7'd1;
                if (tries == 7'd119) begin err <= 1'b1; st <= E_RUN; end
                else st <= E_SEEK;
            end else if (ok68 && !stopirq && !retry && snd_quiet) begin
                ss_freeze <= 1'b1;
                sv_n <= vcount;
                sv_stop <= fx_uaddr == SS_STOP_UA;
                feed_save <= 1'b1;
                cnt <= '0; st <= E_SDUMP;
            end
        end

        E_SDUMP: begin
            cnt <= cnt + 8'd1;
            if (cnt == 8'd0) begin
                // frozen: what the small ports give, and SSP (the rest by the code)
                st_pc <= fx_pc; st_sr <= fx_sr; st_misc <= fx_misc;
                st_grpd <= fx_grpdisp; st_clk <= fx_clk;
                sv_phase <= fx_phase; sv_hold <= fx_hold;
                ssp_we <= 1'b1;
            end
            // then the 68000 in its reset at the boundary, its clock run a
            // while (the register write the latched microword would make dropped)
            if (cnt == 8'd1) begin ss_park68 <= 1'b0; ss_rst68 <= 1'b1; fx_kill <= 1'b1; end
            if (cnt == 8'd3)  ss_run68 <= 1'b1;
            if (cnt == 8'd59) begin ss_run68 <= 1'b0; cnt <= '0; st <= E_R0; end
        end

        E_FROZEN: begin
            // readable once the swap's clear is done
            if (cnt != 8'hff) cnt <= cnt + 8'd1;
            if (ss_go && !rd_busy && ready) begin s_seen <= 1'b0; st <= E_WAITS; end
        end

        E_WAITS:
            if (ss_save) begin
                // a save before a load has let go: the state as it was written
                cnt <= 8'd3; st <= E_FROZEN;
            end else if (vbl_rise) begin
                ss_settle <= 1'b1; st <= E_WAITN;
            end

        E_WAITN:
            if (ss_save) begin
                // (as above, in the lines before it would have)
                cnt <= 8'd3; st <= E_FROZEN;
            end else if (vcount == sv_n) begin
                // let go, all in one clock
                ss_freeze <= 1'b0; ss_park68 <= 1'b0;
                loaded <= 1'b0; st <= E_RUN;
            end

        // ---------------------------------------------------------- a load
        E_LSTOP: begin
            // the 68000's clock run in its reset a while before its registers
            // are written: fx68k clears its bus cycle's latches only on its
            // enables, and the nanocode latched for the microword the reset
            // cut short writes a register on the first T3
            cnt <= cnt + 8'd1;
            if (cnt == 8'd2)   ss_run68 <= 1'b1;
            if (cnt == 8'd58)  ss_run68 <= 1'b0;
            if (cnt == 8'd128) ss_sysrst <= 1'b0;
            if (cnt == 8'd130) st <= E_LOADING;
        end

        E_LOADING:
            if (ss_go && !wr_busy) begin
                cnt <= '0; st <= E_R0;
            end

        E_R0: begin
            cnt <= cnt + 8'd1;
            if (cnt == 8'd0) ss_run68 <= 1'b1;
            if (cnt == 8'd4) begin
                // out of its reset, alone, through the code to the dispatch
                // the state was saved after (the JMP's)
                ss_rst68 <= 1'b0; ss_feed <= 1'b1; f_last <= 1'b0;
                ss_vec_pc <= st_pc - (sv_stop ? SS_STOP_PC : SS_START_PC);
                wait_t <= '0; st <= E_R1;
            end
        end

        E_R1: begin
            wait_t <= wait_t + 22'd1;
            if (fx_atdisp && ss_parkdisp68) begin ss_run68 <= 1'b0; cnt <= '0; st <= E_R2; end
            else if (&wait_t) begin err <= 1'b1; cnt <= '0; st <= E_R4; end
        end

        E_R2: begin
            // the decision its dispatch takes, and the SR
            cnt <= cnt + 8'd1;
            if (cnt == 8'd3) begin fx_grpwe <= 1'b1; fx_grpd <= st_grpd; fx_srwe <= 1'b1; fx_srd <= st_sr; end
            if (cnt == 8'd5) begin
                ss_parkdisp68 <= 1'b0; ss_park68 <= 1'b1; ss_run68 <= 1'b1; retry <= 1'b0;
                wait_t <= '0; st <= E_R3;
            end
        end

        E_R3: begin
            wait_t <= wait_t + 22'd1;
            // (in STOP, round its loop until the PC is the saved one)
            if (retry) begin
                if (!fx_atstart) begin retry <= 1'b0; ss_park68 <= 1'b1; end
            end else if (fx_atstart && fx_busidle && !cpu_as && ss_park68) begin
                if (fx_pc == st_pc) begin ss_run68 <= 1'b0; cnt <= '0; st <= E_R4; end
                else begin retry <= 1'b1; ss_park68 <= 1'b0; end
            end
            if (&wait_t) begin err <= 1'b1; cnt <= '0; st <= E_R4; end
        end

        E_R4: begin
            // parked at its boundary: what it holds there, and its phase
            cnt <= cnt + 8'd1;
            if (cnt == 8'd3) begin
                fx_srwe <= 1'b1;   fx_srd <= st_sr;
                fx_miscwe <= 1'b1; fx_miscd <= st_misc;
                fx_grpwe <= 1'b1;  fx_grpd <= {5'd0, st_misc[15:5]};
                fx_clkwe <= 1'b1;  fx_clkd <= st_clk;
                fx_phasewe <= 1'b1; fx_phased <= sv_phase;
                fx_holdwe <= 1'b1; fx_holdd <= sv_hold;         // and the data input it holds
            end
            if (cnt == 8'd5) begin
                cnt <= '0;
                st <= Z80 ? E_Z0 :                // the Z80 next
                      feed_save ? E_FROZEN : E_D0;              // a save's 68000 is back
            end
        end

        // ---- the Z80 board's Z80, put back at its boundary
        E_Z0: begin z_go <= 1'b1; z_save <= feed_save; wait_t <= '0; st <= E_Z1; end
        E_Z1: begin
            wait_t <= wait_t + 22'd1;
            if (z_done && !z_go) begin cnt <= '0; st <= feed_save ? E_FROZEN : E_D0; end
            else if (&wait_t) begin err <= 1'b1; cnt <= '0; st <= feed_save ? E_FROZEN : E_D0; end
        end

        // ---- the sprites: the page on screen drawn again, the other cleared
        E_D0: begin
            // a swap, once nothing is drawing or clearing (one or two, until
            // the page to draw is the one being written, fresh from its clear)
            if (cnt != 8'hff) cnt <= cnt + 8'd1;
            if (cnt > 8'd4 && fb_idle_r) begin ss_swap <= 1'b1; cnt <= '0; st <= E_D1; end
        end
        E_D1: begin
            if (cnt != 8'hff) cnt <= cnt + 8'd1;
            if (cnt > 8'd8 && fb_idle_r) begin
                cnt <= '0;
                if (write_page == ~sv_wpage) begin
                    ss_redraw <= 1'b1;
                    rd_bank <= sv_bank; rd_ox <= sv_ox; rd_oy <= sv_oy;
                    rd_fixed <= sv_fixed; rd_hflip <= sv_hflip;
                    st <= E_D2;
                end else st <= E_D0;
            end
        end
        E_D2: begin
            cnt <= cnt + 8'd1;
            if (cnt == 8'd4) begin ss_draw <= 1'b1; cnt <= '0; st <= E_D3; end
        end
        E_D3: begin
            if (cnt != 8'hff) cnt <= cnt + 8'd1;
            if (cnt > 8'd8 && fb_idle_r) begin ss_redraw <= 1'b0; ss_swap <= 1'b1; cnt <= '0; st <= E_D4; end
        end
        E_D4: begin
            if (cnt != 8'hff) cnt <= cnt + 8'd1;
            if (cnt > 8'd8 && fb_idle_r) begin
                if (write_page != sv_wpage) err <= 1'b1;
                loaded <= 1'b1; st <= E_WAITS;
            end
        end

        default: st <= E_RUN;
        endcase

        if (rst) begin
            st <= E_RUN; err <= 1'b0; ld_bad <= 1'b1; ss_refused <= 1'b0;
            rd_busy <= 1'b0; wr_busy <= 1'b0;
            ss_freeze <= 1'b0; ss_sysrst <= 1'b0;
            ss_park68 <= 1'b0; ss_parkdisp68 <= 1'b0; ss_rst68 <= 1'b0; ss_run68 <= 1'b0;
            ss_feed <= 1'b0; f_last <= 1'b0; feed_save <= 1'b0; loaded <= 1'b0; retry <= 1'b0;
            ss_redraw <= 1'b0;
        end
    end

endmodule

`default_nettype wire
