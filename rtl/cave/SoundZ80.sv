// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — Air Gallet's and Sailor Moon's sound
// board, as MAME has it (cave.cpp's agallet machine, sailormn_sound_map and
// sailormn_sound_portmap at 0.289): a Z80 at 8 MHz, a YM2151 at 4 MHz and two
// OKI M6295s at 2.112 MHz, mono, in place of Sound's YMZ280B.
//
// The Z80 is TV80 (Guy Hutchison's Verilog port of T80, MIT) on a clock
// enable. Its map:
//   0000-3fff  the ROM's first 16 KB, on chip (written as the image is
//              loaded, io_load_*)
//   4000-7fff  a 16 KB bank of the ROM's 32 (port 00), read through a line
//              cache from the sound ROM port
//   c000-dfff  8 KB of RAM, mirrored at e000-ffff
// and its ports:
//   00 w  the bank (& 1f)         10 w  a reply to the 68000 (a 32-entry FIFO)
//   20 r  0 (the flags)           30/40 r  the 68000's 16-bit latch, low/high
//   50/51 the YM2151 (50 reads ff, 51 its status)
//   60 OKI 0, 70 w its banks      80 OKI 1, c0 w its banks
// The latch: a 68000 write sets it and holds NMI until either half is read
// (generic_latch_16); the YM2151's IRQ is the Z80's INT. The 68000 reads the
// FIFO (io_reply, io_reply_rd) and whether it is empty; a reply written to a
// full FIFO is dropped, as MAME drops it.
//
// The Z80 keeps MAME's time. MAME's Z80 makes an access at the start of its
// M-cycle and takes an interrupt or NMI at the first instruction boundary at
// or after the line goes up – a timer's expiry, the 68000's write to the
// latch. TV80 makes its accesses at T1's end at the earliest and decides on
// an interrupt from what it sampled two T-states before the boundary. So the
// Z80 runs a T-state and a clock ahead of the chips (LAG0), its ports make
// each access on the clock after T1's enable (act); INT is shown to it as it
// will be at the boundary the sample decides, the YM2151's timers counted
// ahead (they are all that raises it); and the whole sound board runs SYNC
// clocks behind the board, so that the 68000's command is known that long
// before the sound board's time reaches it, and NMI can be shown early too.
// A reply reaches the 68000 SYNC clocks after MAME's time; MAME's own 68000
// sees a reply only when the scheduler has run the Z80, often much later.
//
// The Z80's T-states fall on every 4th clock. When a read of the banked
// window misses the cache, the Z80 stands still (no enable) until the line
// is in, and then runs on every clock until it has made up the clocks it
// stood, so that what it does at its ports after that lands where MAME's
// does. With the cache two-way and the next line fetched ahead, Air
// Gallet's music misses a few times a minute and Sailor Moon's only in its
// boot checksum.
//
// The YM2151 (rtl/cave/YM2151.sv) has phiM on every 8th clock and counts its
// timers and busy flag on the 8 MHz enable (TSCALE 2); the OKIs are
// SoundOki's engine at 16,000 Hz with cave.cpp's nibble banks; all three
// count from the sound board's reset (MAME's time 0 there, SYNC clocks after
// the board's). The mix is MAME's:
// the YM2151's left and right at 0.30, each OKI at 1.0 (half SoundOki's
// sums), times the shell's gain (io_gain: 1.0 at MAME's levels; the Volume
// setting's), clamped to 16 bits, held, and strobed at 88,200 Hz for the
// shell's resampler.
//
// The sound ROM port's addresses are the Z80's ROM at 0, OKI 0's 2 MB at
// 0x80000 and OKI 1's at 0x280000 (build_rom.py's z80, oki0 and oki1, one
// after another): the cache's line fills and the OKIs' reads share it, a fill
// the Z80 waits for first. One read at a time, its address held until its
// byte is back (CaveSoundRomReadFreezer answers only the address it is
// shown).
//
// PWR: Power Instinct 2's and Gogetsuji Legends' board (cave.cpp's pwrinst2
// machine), the same Z80, latch, FIFO and timekeeping round other chips: a
// YM2203 at 4 MHz (rtl/cave/YM2203.sv) and two OKIs at 3 MHz behind an
// NMK112. Its map:
//   0000-7fff  the ROM's first 32 KB, on chip
//   8000-bfff  a 16 KB bank of the ROM's 8 (port 80)
//   e000-ffff  8 KB of RAM
// and its ports:
//   00 OKI 0   08 OKI 1           10-17 w  the NMK112
//   40/41 the YM2203              50 w  a reply (51 w: nothing)
//   60/70 r  the latch, high/low  80 w  the bank (& 7)
// The mix: the YM2203's FM at 0.80 and each of its SSG's voices at 0.40,
// OKI 0 at 0.80 and OKI 1 at 1.0. The SSG steps at 500 kHz, so what is taken
// at 88,200 Hz is its average over the 362 clocks after the last strobe. The
// image has OKI 0's 4 MB at 0x20000 and OKI 1's at 0x420000.
//
// Save states (rtl/top/cave68000_state.sv). With io_ss_park up, io_ss_quiet
// says the clock has come where all of it can stop at once: the Z80 at an
// instruction boundary – the opcode fetch's T2, nothing being acknowledged
// and no prefix fetched (tv80_core's ss_boundary) – with no T-state due on
// this clock, the YM2151 and the OKIs between samples, and no command on its
// way. The Z80 is never stopped out of its own time: one that stood while
// the chips finished would make its next port accesses late. Under the freeze
// (io_pause, and io_ss_hold for the output strobe) the board owns the state
// (io_ss_own), a 16-bit word at a time at io_ss_addr, the state file's word
// address:
//   0200-03ff  the OKIs (SoundOki's port)    0400-05ff  the YM2151's (YM2203's)
//   0600-060f  the Z80's registers (tv80_core's port; 3, the PC, and 4, the
//              interrupt word, are kept here and put back with it)
//   0610-061f  this board's words (the list at io_ss_q)
//   0620-063f  the reply FIFO, a byte a word
//   2000-2fff  the 8 KB of RAM, two bytes a word, the even one high
// io_ss_zgo then puts the Z80 back at its boundary, the same way after a
// save (io_ss_zsave: from where it stands) and a load (from its reset): its
// interrupts held off, it is run on a JP to its PC fed on its data bus, its
// clock every clock, until it stands at that PC's opcode fetch again; then
// its interrupt word is put back, and io_ss_zdone. So the run that saved and
// the run that loaded go on from the same core.

`default_nettype none

module SoundZ80 #(
  parameter integer SETS_LOG2 = 7,      // the cache: two ways of 2^SETS_LOG2 8-byte lines
  parameter integer LAG0 = 8,           // the Z80 starts LAG0 - 3 clocks ahead of the chips
  parameter integer PWR = 0,            // Power Instinct 2's board (below)
  parameter integer SYNC = 16           // the sound board's time this many clocks behind the board's
) (
  input  wire        clock,             // clk_cpu, 32 MHz
  input  wire        reset,
  input  wire        io_pause,          // the board paused: everything stands still
  input  wire        io_flush,          // a save state's settle point: the line cache emptied (once no fill runs)

  // the ROM's first 16 KB (PWR: 32), as the image is loaded
  input  wire        io_load_clock,
  input  wire        io_load_wr,
  input  wire [13:0] io_load_addr,      // word address in the Z80's ROM (13 bits, not PWR)
  input  wire [15:0] io_load_data,      // [7:0] the even byte, as the SDRAM holds the image

  // the 68000's side
  input  wire        io_cmd_wr,         // a one-clock strobe
  input  wire [15:0] io_cmd_data,
  input  wire        io_reply_rd,       // the head of the FIFO taken
  output wire [15:0] io_reply,
  output wire        io_reply_empty,

  // the sound ROM port: one byte a read
  output wire        io_rom_rd,
  output wire [24:0] io_rom_addr,
  input  wire [7:0]  io_rom_dout,
  input  wire        io_rom_wait_n,
  input  wire        io_rom_valid,

  // audio
  input  wire [11:0] io_gain,           // the speaker's gain, 1024 = 1.0 (CaveSoundGain)
  output reg  [15:0] io_audio,          // held between strobes
  output reg         io_audio_valid,    // 88,200 Hz
  output reg         io_overrun,        // an OKI sample late, or the YM2151's queue full

  // the harness's taps: each access the Z80 makes, on the clock it is made
  output reg         dbg_act,           // an access made at the ports' time (see act)
  output reg         dbg_acc,           // the access's data taken
  output reg         dbg_acc_io,
  output reg         dbg_acc_wr,
  output reg         dbg_acc_m1,
  output reg  [15:0] dbg_acc_addr,
  output reg  [7:0]  dbg_acc_data,
  output reg  [7:0]  dbg_acc_late,      // clocks behind the Z80's own time
  output reg  [39:0] dbg_acc_time,      // the sound board's clock the access was made on, less dbg_acc_late
  output wire        dbg_ym_sample,
  output wire signed [15:0] dbg_ym_left,
  output wire signed [15:0] dbg_ym_right,
  output wire [15:0] dbg_ssg,           // (PWR) the YM2203's SSG; its FM is dbg_ym_left
  output wire        dbg_oki_sv0,
  output wire        dbg_oki_sv1,
  output wire signed [19:0] dbg_oki_s0,
  output wire signed [19:0] dbg_oki_s1,
  output wire        dbg_hold,          // the Z80 standing for the banked ROM

  // save states (above)
  input  wire        io_ss_hold,
  input  wire        io_ss_park,
  output wire        io_ss_quiet,
  input  wire        io_ss_own,
  input  wire [13:0] io_ss_addr,
  input  wire        io_ss_we,
  input  wire [15:0] io_ss_d,
  output reg  [15:0] io_ss_q,
  input  wire        io_ss_zgo,
  input  wire        io_ss_zsave,
  output reg         io_ss_zdone
);

  // ------------------------------------------------------------- the clocks
  // The sound board's reset ends SYNC clocks after the board's; its time
  // (stime, MAME's time on the sound board) counts from there.
  reg  [4:0]  syncCnt;
  reg         sreset;
  always @(posedge clock)
    if (reset) begin
      syncCnt <= 5'd0;
      sreset <= 1'b1;
    end else if (syncCnt != SYNC[4:0] - 5'd1)
      syncCnt <= syncCnt + 5'd1;
    else
      sreset <= 1'b0;

  // phiM on every 8th clock, the 8 MHz enable on every 4th, from reset
  reg  [2:0] cnt;
  reg  [39:0] stime;
  wire       phiM = !io_pause && cnt == 3'd0;
  wire       ce8  = !io_pause && cnt[1:0] == 2'd0;
  always @(posedge clock)
    if (sreset) begin
      cnt <= 3'd0;
      stime <= 40'd0;
    end else if (ssCntW)
      cnt <= io_ss_d[7:5];
    else if (!io_pause) begin
      cnt <= cnt + 3'd1;
      stime <= stime + 40'd1;
    end

  // The Z80's enable: lag counts the clocks it is behind its own time, plus
  // 3; a T-state is due when lag reaches 3.
  reg  [7:0] lag;
  wire       hold;
  wire       zBoundary;
  wire       cenZ = !io_pause && !hold && lag >= 8'd3;
  wire       ssLagW, ssCntW;
  always @(posedge clock)
    if (sreset)         lag <= LAG0[7:0];
    else if (ssLagW)    lag <= io_ss_d[15:8];
    else if (!io_pause) lag <= lag + 8'd1 - (cenZ ? 8'd4 : 8'd0);

  // ---------------------------------------------------------------- the Z80
  wire        m1_n, iorq, no_read, write, halt_n, intcycle_n;
  wire [15:0] A;
  wire [7:0]  dout;
  wire [6:0]  mc, ts;
  reg  [7:0]  di;
  reg  [7:0]  diReg;
  reg         nmiPending;
  wire        ymIrq;
  wire        intAhead;
  // a save state's: the core run on fed code (zFeed), its port
  reg         zFeed;
  reg  [2:0]  zSt;
  reg  [15:0] zPc, zMisc;
  reg  [1:0]  zPh;                      // the JP's cycles seen: 1 its M2, 2 its M3, 3 the M1 after
  wire        zFeedCe;
  wire        cenT = cenZ | zFeedCe;
  wire        zOwn;
  wire        zWe;
  wire [3:0]  zA;
  wire [15:0] zD, zQ;

  tv80_core #(.Mode (0), .IOWait (1)) z80 (
    .reset_n    (!sreset),
    .clk        (clock),
    .cen        (cenT),
    .wait_n     (1'b1),
    .int_n      (!intAhead),
    .nmi_n      (!nmiPending),
    .busrq_n    (1'b1),
    .dinst      (di),
    .di         (diReg),
    .m1_n       (m1_n),
    .iorq       (iorq),
    .no_read    (no_read),
    .write      (write),
    .rfsh_n     (),
    .halt_n     (halt_n),
    .busak_n    (),
    .A          (A),
    .dout       (dout),
    .mc         (mc),
    .ts         (ts),
    .intcycle_n (intcycle_n),
    .IntE       (),
    .stop       (),
    .ss_q       (zQ),
    .ss_boundary (zBoundary),
    .ss_own     (zOwn),
    .ss_noint   (zFeed),
    .ss_we      (zWe),
    .ss_a       (zA),
    .ss_d       (zD)
  );

  // What the M-cycle is (tv80s's decode): an opcode fetch (or the interrupt
  // acknowledge) in M1, else a read or a write unless the cycle is internal.
  // Its data is taken on the enable that ends T2 (take). MAME makes an
  // access at the start of its M-cycle, before the cycle's clocks; the ports
  // here make it on the clock after T1's enable (act), the first on which
  // the address, the direction and a write's data are all out, and the Z80
  // runs a T-state ahead of the chips (LAG0) so that this clock is MAME's.
  // What an I/O read gets is taken from the port then and held for T2.
  wire isM1    = mc[0];
  wire isIack  = isM1 && !intcycle_n;
  wire isRead  = isM1 ? intcycle_n : (!no_read && !write);
  wire isWrite = !isM1 && write;
  wire isIo    = !isM1 && iorq;
  wire inT2    = ts[2];
  wire memRd   = inT2 && isRead && !isIo;
  wire take    = cenZ && inT2 && (isRead || isWrite || isIack);
  wire memWr   = take && !isIo && isWrite;
  reg  act, t1Seen;
  reg  [7:0] actLate;
  always @(posedge clock)
    if (sreset) begin
      act <= 1'b0;
      t1Seen <= 1'b0;
      actLate <= 8'd0;
    end else begin
      act <= cenZ && ts[1] && !t1Seen;
      if (cenZ) begin
        t1Seen <= ts[1];
        if (ts[1] && !t1Seen)
          actLate <= lag - 8'd3;
      end
    end
  wire ioRd    = act && isIo && isRead;
  wire ioWr    = act && isIo && isWrite;
  wire [7:0] port = A[7:0];

  // the ports' decode
  wire        pBank  = port == (PWR != 0 ? 8'h80 : 8'h00);
  wire        pReply = port == (PWR != 0 ? 8'h50 : 8'h10);
  wire        pLatLo = port == (PWR != 0 ? 8'h70 : 8'h30);
  wire        pLatHi = port == (PWR != 0 ? 8'h60 : 8'h40);
  wire        pYm    = port[7:1] == (PWR != 0 ? 7'h20 : 7'h28);
  wire        pOki0  = port == (PWR != 0 ? 8'h00 : 8'h60);
  wire        pOki1  = port == (PWR != 0 ? 8'h08 : 8'h80);
  wire        pPage  = PWR != 0 ? port[7:3] == 5'b00010 : port == 8'h70 || port == 8'hc0;
  wire [2:0]  pageNo = PWR != 0 ? port[2:0] : {port[7], 2'b00};

  // ----------------------------------------------------------- the memories
  // The fixed 16 KB (32), written on the loader's clock
  localparam integer FW = PWR != 0 ? 14 : 13;
  reg  [15:0] fixedRom [0:(1<<FW)-1];
  reg  [15:0] fixedQ;
  always @(posedge io_load_clock)
    if (io_load_wr) fixedRom[io_load_addr[FW-1:0]] <= io_load_data;
  always @(posedge clock)
    fixedQ <= fixedRom[A[FW:1]];

  // the 8 KB of RAM, its even and odd bytes apart (a save state's word is
  // one of each)
  reg  [7:0]  ramE [0:4095];
  reg  [7:0]  ramO [0:4095];
  reg  [7:0]  ramEQ, ramOQ;
  wire        own;                      // the save state's, not feeding
  wire        ssRam = io_ss_addr[13:12] == 2'b10;
  wire [11:0] ramA  = own ? io_ss_addr[11:0] : A[12:1];
  wire        inRam = A[15:14] == 2'b11 && (PWR == 0 || A[13]);
  wire        ramWr = memWr && inRam;
  always @(posedge clock) begin
    if (own ? io_ss_we && ssRam : ramWr && !A[0])
      ramE[ramA] <= own ? io_ss_d[15:8] : dout;
    if (own ? io_ss_we && ssRam : ramWr && A[0])
      ramO[ramA] <= own ? io_ss_d[7:0] : dout;
    ramEQ <= ramE[ramA];
    ramOQ <= ramO[ramA];
  end

  localparam [1:0] R_FIXED = 2'd0, R_WINDOW = 2'd1, R_NONE = 2'd2, R_RAM = 2'd3;
  wire        inFixed  = PWR != 0 ? !A[15] : A[15:14] == 2'b00;
  wire        inWindow = A[15:14] == (PWR != 0 ? 2'b10 : 2'b01);
  reg  [1:0]  regionQ;
  reg         byteQ;
  always @(posedge clock) begin
    regionQ <= inFixed ? R_FIXED : inWindow ? R_WINDOW : inRam ? R_RAM : R_NONE;
    byteQ <= A[0];
  end
  wire [7:0]  ramQ = byteQ ? ramOQ : ramEQ;

  // ------------------------------------------------------ the banked window
  // Two ways of 2^SETS_LOG2 lines of 8 bytes; a line is the ROM's byte
  // address [18:3], its set the low bits, its tag the rest.
  localparam integer SETS = 1 << SETS_LOG2;
  localparam integer TW = 16 - SETS_LOG2;
  reg  [4:0]  bank;
  wire [18:0] romAddr = {bank, A[13:0]};
  wire [15:0] zLine   = romAddr[18:3];
  wire [15:0] nLine   = zLine + 16'd1;

  (* ramstyle = "MLAB, no_rw_check" *) reg [TW:0] tag0 [0:SETS-1];   // {valid, tag}
  (* ramstyle = "MLAB, no_rw_check" *) reg [TW:0] tag1 [0:SETS-1];
  reg  [SETS-1:0] lru;                  // the way to fill next
  reg  [7:0]  lineData [0:2*SETS*8-1];
  reg  [7:0]  lineQ;

  wire [SETS_LOG2-1:0] zSet = zLine[SETS_LOG2-1:0];
  wire [TW-1:0]        zTag = zLine[15:SETS_LOG2];
  wire [SETS_LOG2-1:0] nSet = nLine[SETS_LOG2-1:0];
  wire [TW-1:0]        nTag = nLine[15:SETS_LOG2];
  wire zHit0 = tag0[zSet] == {1'b1, zTag};
  wire zHit1 = tag1[zSet] == {1'b1, zTag};
  wire zHit  = zHit0 || zHit1;
  wire nHit  = tag0[nSet] == {1'b1, nTag} || tag1[nSet] == {1'b1, nTag};

  // the line fill: 8 byte reads on the port
  reg         filling, fillDemand, fillPending;
  reg  [15:0] fillLine;
  reg         fillWay;
  reg  [2:0]  fillCount;
  reg         pfValid;
  reg  [15:0] pfLine;
  reg         initDone;
  reg  [SETS_LOG2-1:0] initSet;
  wire [SETS_LOG2-1:0] fillSet = fillLine[SETS_LOG2-1:0];

  reg  hitQ;
  always @(posedge clock) begin
    lineQ <= lineData[{zHit1, zSet, romAddr[2:0]}];
    hitQ <= zHit;
  end

  // the Z80 in T2 of a read of the window whose byte is not out of the cache
  wire windowRd = memRd && inWindow && !zFeed;
  assign hold = windowRd && !(hitQ && zHit);
  assign dbg_hold = hold;

  wire fillingZ = filling && fillLine == zLine;
  wire fillingN = filling && fillLine == nLine;
  wire demand   = windowRd && !zHit && !fillingZ;

  // ------------------------------------------------------ the port, shared
  wire        okiRd;
  wire [24:0] okiAddr;
  wire        okiValid;
  reg         romBusy;
  reg         romOwnerFill;
  wire        fillWants = filling && !fillPending;
  wire        selFill = !romBusy && fillWants && (fillDemand || !okiRd);
  wire        selOki  = !romBusy && !selFill && okiRd;
  reg  [24:0] romAddrHeld;               // the read outstanding, held till its byte is back
  assign io_rom_rd   = selFill || selOki;
  assign io_rom_addr = romBusy ? romAddrHeld : selFill ? {6'd0, fillLine, fillCount} : okiAddr;
  wire        okiWait_n = selOki && io_rom_wait_n;
  assign okiValid = io_rom_valid && romBusy && !romOwnerFill;
  wire        fillValid = io_rom_valid && romBusy && romOwnerFill;

  always @(posedge clock) begin
    if (sreset) begin
      romBusy <= 1'b0;
      romOwnerFill <= 1'b0;
    end else begin
      if (io_rom_rd && io_rom_wait_n) begin
        romBusy <= 1'b1;
        romOwnerFill <= selFill;
        romAddrHeld <= io_rom_addr;
      end else if (io_rom_valid)
        romBusy <= 1'b0;
    end
  end

  // ------------------------------------------------------------ the cache
  // (a flush asked while a line fills waits for it)
  reg  flushPend;
  always @(posedge clock)
    if (sreset || !filling) flushPend <= 1'b0;
    else if (io_flush)      flushPend <= 1'b1;
  always @(posedge clock) begin
    if (sreset) begin
      filling <= 1'b0;
      fillDemand <= 1'b0;
      fillPending <= 1'b0;
      pfValid <= 1'b0;
      initDone <= 1'b0;
      initSet <= {SETS_LOG2{1'b0}};
      lru <= {SETS{1'b0}};
    end else if ((io_flush || flushPend) && !filling) begin
      // swept again from set 0, as after reset
      pfValid <= 1'b0;
      initDone <= 1'b0;
      initSet <= {SETS_LOG2{1'b0}};
      lru <= {SETS{1'b0}};
    end else if (!initDone) begin
      initSet <= initSet + 1'd1;
      if (initSet == SETS[SETS_LOG2-1:0] - 1'd1)
        initDone <= 1'b1;
    end else begin
      // the next line, wanted when the Z80 reads a line
      if (take && !isIo && isRead && inWindow && !nHit && !fillingN) begin
        pfValid <= 1'b1;
        pfLine <= nLine;
      end
      if (take && !isIo && isRead && inWindow)
        lru[zSet] <= !zHit1;

      if (!filling) begin
        if (demand || pfValid) begin
          filling <= 1'b1;
          fillDemand <= demand;
          fillLine <= demand ? zLine : pfLine;
          fillCount <= 3'd0;
          if (demand) begin
            // the next line too, after this one
            if (!nHit) begin
              pfValid <= 1'b1;
              pfLine <= nLine;
            end
          end else
            pfValid <= 1'b0;
          // the way not used last, its tag cleared (the tags' write port, below)
          fillWay <= lru[victimSet];
          lru[victimSet] <= !lru[victimSet];
        end
      end else begin
        if (selFill && io_rom_wait_n)
          fillPending <= 1'b1;
        if (fillValid) begin
          fillPending <= 1'b0;
          fillCount <= fillCount + 3'd1;
          if (fillCount == 3'd7)
            filling <= 1'b0;
        end
      end
    end
  end

  always @(posedge clock)
    if (fillValid)
      lineData[{fillWay, fillSet, fillCount}] <= io_rom_dout;

  // the tags' one write port: cleared at reset, a victim's cleared when its
  // fill begins, written when the fill's last byte is in
  wire [SETS_LOG2-1:0] victimSet = demand ? zSet : pfLine[SETS_LOG2-1:0];
  reg                  tagWe0, tagWe1;
  reg  [SETS_LOG2-1:0] tagWa;
  reg  [TW:0]          tagWd;
  always @* begin
    tagWe0 = 1'b0;
    tagWe1 = 1'b0;
    tagWa  = fillSet;
    tagWd  = {1'b1, fillLine[15:SETS_LOG2]};
    if (!initDone) begin
      tagWe0 = 1'b1;
      tagWe1 = 1'b1;
      tagWa  = initSet;
      tagWd  = {(TW+1){1'b0}};
    end else if (!filling && (demand || pfValid)) begin
      tagWe0 = !lru[victimSet];
      tagWe1 = lru[victimSet];
      tagWa  = victimSet;
      tagWd  = {(TW+1){1'b0}};
    end else if (filling && fillValid && fillCount == 3'd7) begin
      tagWe0 = !fillWay;
      tagWe1 = fillWay;
    end
  end
  always @(posedge clock) begin
    if (tagWe0) tag0[tagWa] <= tagWd;
    if (tagWe1) tag1[tagWa] <= tagWd;
  end

  // ----------------------------------------------------- the 68000's side
  // The command, written on the board's time, goes down a line of SYNC
  // clocks to the sound board's (68000 commands are 50 us apart at least).
  reg  [SYNC-1:0] cmdLine;
  reg  [15:0] cmdHeld;
  always @(posedge clock)
    if (reset)
      cmdLine <= {SYNC{1'b0}};
    else if (!io_pause) begin
      cmdLine <= {cmdLine[SYNC-2:0], io_cmd_wr};
      if (io_cmd_wr)
        cmdHeld <= io_cmd_data;
    end

  reg  [15:0] latch;
  reg  [7:0]  fifo [0:31];
  reg  [4:0]  wptr, rptr;
  reg         empty;
  wire        push = ioWr && pReply;
  wire        pushOk = push && (empty || wptr != rptr);
  wire        pop = io_reply_rd && !empty;
  wire [4:0]  rptrNext = rptr + {4'd0, pop};
  // (a save state's at its byte)
  wire        ssFifo  = io_ss_addr[13:5] == 9'h031;
  wire        ssFifoW = own && io_ss_we && ssFifo;
  wire [4:0]  fifoRa  = own ? io_ss_addr[4:0] : rptr;
  wire [7:0]  fifoQ   = fifo[fifoRa];

  assign io_reply = {8'h00, fifoQ};
  assign io_reply_empty = empty;
  // One write port: the Z80's push, or the save state's byte while the
  // engine owns the board (the Z80 parked, no push). Quartus still builds it
  // from registers, as its read address is muxed for the save state.
  wire        fifoWe = !sreset && (pushOk || ssFifoW);
  wire [4:0]  fifoWa = ssFifoW ? io_ss_addr[4:0] : wptr;
  wire [7:0]  fifoWd = ssFifoW ? io_ss_d[7:0] : dout;
  always @(posedge clock)
    if (fifoWe)
      fifo[fifoWa] <= fifoWd;
  wire        ssWordW = own && io_ss_we && io_ss_addr[13:4] == 10'h061;
  wire [3:0]  ssWord  = io_ss_addr[3:0];
  assign ssLagW = ssWordW && ssWord == 4'd0;
  assign ssCntW = ssWordW && ssWord == 4'd0;

  always @(posedge clock) begin
    if (sreset) begin
      latch <= 16'h0000;
      nmiPending <= 1'b0;
      wptr <= 5'd0;
      rptr <= 5'd0;
      empty <= 1'b1;
      bank <= 5'd0;
    end else begin
      if (ioRd && (pLatLo || pLatHi))
        nmiPending <= 1'b0;
      // MAME runs the Z80 up to the command's time rounded down to the
      // Z80's own cycle (its scheduler counts whole cycles), then writes the
      // latch and raises NMI: so both count from up to 3 clocks before the
      // command, and NMI is shown 9 clocks earlier still, as the Z80
      // samples it
      if (cmdLine[SYNC-14])
        nmiPending <= 1'b1;
      if (cmdLine[SYNC-5])
        latch <= cmdHeld;
      if (pushOk)
        wptr <= wptr + 5'd1;
      rptr <= rptrNext;
      empty <= pushOk ? 1'b0 : pop ? (rptrNext == wptr) : empty;
      if (ioWr && pBank)
        bank <= PWR != 0 ? {2'b00, dout[2:0]} : dout[4:0];
      if (ssWordW)
        case (ssWord)
          4'd1: begin bank <= io_ss_d[15:11]; nmiPending <= io_ss_d[10]; empty <= io_ss_d[9]; wptr <= io_ss_d[8:4]; end
          4'd2: rptr <= io_ss_d[15:11];
          4'd3: latch <= io_ss_d;
          default: ;
        endcase
    end
  end

  // -------------------------------------------------------------- the chips
  wire [7:0]  ymDout;
  wire        ymSample, ymOverrun;
  wire signed [15:0] ymLeft, ymRight;
  wire        tmrArmA, tmrArmB;
  wire [23:0] tmrCntA, tmrCntB;

  // INT as it will be at the boundary the Z80's sample on this enable
  // decides, 9 clocks on in its own time (fewer when it is behind): raised
  // already, or a timer expiring by then. A timer expires on its count-th
  // 8 MHz enable from now.
  wire signed [9:0]  ahead = 10'sd12 - $signed({2'b00, lag});
  wire        [1:0]  toCe8 = 2'd0 - cnt[1:0];
  wire        [26:0] offA  = {25'd0, toCe8} + {1'b0, tmrCntA, 2'b00} - 27'd4;
  wire        [26:0] offB  = {25'd0, toCe8} + {1'b0, tmrCntB, 2'b00} - 27'd4;
  wire        soonA = tmrArmA && tmrCntA != 24'd0 && !ahead[9] && offA <= {17'd0, ahead};
  wire        soonB = tmrArmB && tmrCntB != 24'd0 && !ahead[9] && offB <= {17'd0, ahead};
  wire        ymQuiet, okiQuiet;
  wire [15:0] ymSsQ, okiSsQ;
  assign intAhead = ymIrq || soonA || soonB;
  wire        [15:0] ssg;
  generate if (PWR != 0) begin : opn
    YM2203 #(.TSCALE (2)) ym2203 (
      .clock      (clock),
      .reset      (sreset),
      .cen        (phiM),
      .cen_t      (ce8),
      .io_wr      (ioWr && pYm),
      .io_a0      (A[0]),
      .io_din     (dout),
      .io_dout    (ymDout),
      .io_irq     (ymIrq),
      .io_sample  (ymSample),
      .io_fm      (ymLeft),
      .io_ssg     (ssg),
      .io_tmr_a_arm (tmrArmA),
      .io_tmr_a_cnt (tmrCntA),
      .io_tmr_b_arm (tmrArmB),
      .io_tmr_b_cnt (tmrCntB),
      .io_overrun (ymOverrun),
      .io_ss_quiet (ymQuiet),
      .io_ss_own  (own),
      .io_ss_addr (io_ss_addr[8:0]),
      .io_ss_we   (own && io_ss_we && io_ss_addr[13:9] == 5'd2),
      .io_ss_d    (io_ss_d),
      .io_ss_q    (ymSsQ)
    );
    assign ymRight = 16'sd0;
  end else begin : opm
    YM2151 #(.TSCALE (2)) ym2151 (
      .clock      (clock),
      .reset      (sreset),
      .cen        (phiM),
      .cen_t      (ce8),
      .io_wr      (ioWr && pYm),
      .io_a0      (A[0]),
      .io_din     (dout),
      .io_dout    (ymDout),
      .io_irq     (ymIrq),
      .io_sample  (ymSample),
      .io_left    (ymLeft),
      .io_right   (ymRight),
      .io_ct      (),
      .io_tmr_a_arm (tmrArmA),
      .io_tmr_a_cnt (tmrCntA),
      .io_tmr_b_arm (tmrArmB),
      .io_tmr_b_cnt (tmrCntB),
      .io_overrun (ymOverrun),
      .io_ss_quiet (ymQuiet),
      .io_ss_own  (own),
      .io_ss_addr (io_ss_addr[8:0]),
      .io_ss_we   (own && io_ss_we && io_ss_addr[13:9] == 5'd2),
      .io_ss_d    (io_ss_d),
      .io_ss_q    (ymSsQ)
    );
    assign ssg = 16'd0;
  end endgenerate

  wire [7:0]  okiDout0, okiDout1;
  wire        okiSv0, okiSv1, okiOverrun;
  wire signed [19:0] okiS0, okiS1;
  SoundOki #(
    .RATE_NUM  (PWR != 0 ? 18181 : 1),
    .RATE_DEN  (PWR != 0 ? 32000000 : 2000),
    .BOTH      (1),
    .PAGED     (PWR == 0),
    .LIKE1     (PWR),
    .OKI0_BASE (PWR != 0 ? 25'h020000 : 25'h080000),
    .OKI1_BASE (PWR != 0 ? 25'h420000 : 25'h280000)
  ) oki (
    .clock             (clock),
    .reset             (sreset),
    .io_pause          (io_pause),
    .io_oki_0_wr       (ioWr && pOki0),
    .io_oki_0_din      (dout),
    .io_oki_0_dout     (okiDout0),
    .io_oki_1_wr       (ioWr && pOki1),
    .io_oki_1_din      (dout),
    .io_oki_1_dout     (okiDout1),
    .io_nmk_wr         (ioWr && pPage),
    .io_nmk_addr       (pageNo),
    .io_nmk_din        (dout),
    .io_rom_rd         (okiRd),
    .io_rom_addr       (okiAddr),
    .io_rom_dout       (io_rom_dout),
    .io_rom_wait_n     (okiWait_n),
    .io_rom_valid      (okiValid),
    .io_gain           (12'd1024),       // its io_audio is not used
    .io_audio          (),
    .io_audio_valid    (),
    .io_overrun        (okiOverrun),
    .io_sample_valid_0 (okiSv0),
    .io_sample_valid_1 (okiSv1),
    .io_sample_0       (okiS0),
    .io_sample_1       (okiS1),
    .io_ss_quiet       (okiQuiet),
    .io_ss_hold        (io_ss_hold),
    .io_ss_own         (own),
    .io_ss_addr        (io_ss_addr[8:0]),
    .io_ss_we          (own && io_ss_we && io_ss_addr[13:9] == 5'd1),
    .io_ss_d           (io_ss_d),
    .io_ss_q           (okiSsQ)
  );

  assign dbg_ym_sample = ymSample;
  assign dbg_ym_left   = ymLeft;
  assign dbg_ym_right  = ymRight;
  assign dbg_ssg       = ssg;
  assign dbg_oki_sv0   = okiSv0;
  assign dbg_oki_sv1   = okiSv1;
  assign dbg_oki_s0    = okiS0;
  assign dbg_oki_s1    = okiS1;

  // ------------------------------------------------- what the Z80 reads
  reg  [7:0] ioIn, ioQ;
  always @* begin
    ioIn = 8'h00;                       // 20 and the ports not read
    if (pLatLo)     ioIn = latch[7:0];
    else if (pLatHi) ioIn = latch[15:8];
    else if (pYm)   ioIn = ymDout;
    else if (pOki0) ioIn = okiDout0;
    else if (pOki1) ioIn = okiDout1;
  end
  always @(posedge clock)
    if (ioRd)
      ioQ <= ioIn;

  always @* begin
    if (zFeed)
      di = mc[0] ? 8'hc3 : mc[1] ? zPc[7:0] : zPc[15:8];   // JP zPc
    else if (isIack)
      di = 8'hff;                       // no vector on the bus
    else if (isIo)
      di = ioQ;
    else
      case (regionQ)
        R_FIXED:  di = byteQ ? fixedQ[15:8] : fixedQ[7:0];
        R_WINDOW: di = lineQ;
        R_RAM:    di = ramQ;
        default:  di = 8'h00;
      endcase
  end

  always @(posedge clock)
    if (sreset)
      diReg <= 8'h00;
    else if (cenT && inT2 && !write && !no_read)
      diReg <= di;

  // ----------------------------------------------------------------- the mix
  // 0.30 (L + R) as 19,661 / 65,536, and half each OKI's sum; PWR: the FM
  // (in ymL) at 0.80, 52,429 / 65,536, OKI 0's sum at 0.40, 205 / 512, half
  // OKI 1's, and 0.40 of the SSG's average, its 362 clocks' sum x 1,159 / 2^20
  reg  signed [15:0] ymL, ymR;
  reg  signed [19:0] oki0, oki1;
  wire signed [16:0] ymSum  = {ymL[15], ymL} + {ymR[15], ymR};
  wire signed [32:0] ymProd = ymSum * (PWR != 0 ? 33'sd52429 : 33'sd19661);
  wire signed [28:0] okiProd = oki0 * 29'sd205;
  wire signed [20:0] okiPart = PWR != 0 ? 21'($signed(okiProd[28:9])) : $signed({{2{oki0[19]}}, oki0[19:1]});
  reg  [24:0] ssgAcc;
  reg  [8:0]  ssgCnt;
  wire [36:0] ssgProd = ssgAcc * 37'd1159;
  wire [15:0] ssgPart = PWR != 0 ? ssgProd[35:20] : 16'd0;
  wire signed [21:0] mix = $signed(ymProd[32:16]) +
                           okiPart + $signed({6'd0, ssgPart}) +
                           $signed({{2{oki1[19]}}, oki1[19:1]});
  wire [15:0] mixClamped;               // times the gain (exactly 1.0 at MAME's levels)
  CaveSoundGain #(.W (22)) gainOut (.x (mix), .gain (io_gain), .y (mixClamped));

  reg  [19:0] outAcc;                   // 2646 / 960,000 a clock
  wire [19:0] outNext = outAcc + 20'd2646;

  always @(posedge clock) begin
    io_audio_valid <= 1'b0;
    io_overrun <= 1'b0;
    if (sreset) begin
      ymL <= 16'sd0;  ymR <= 16'sd0;
      ssgAcc <= 25'd0; ssgCnt <= 9'd0;
      oki0 <= 20'sd0; oki1 <= 20'sd0;
      outAcc <= 20'd0;
      io_audio <= 16'h0000;
    end else begin
      if (ymSample) begin
        ymL <= ymLeft;
        ymR <= ymRight;
      end
      if (okiSv0) oki0 <= okiS0;
      if (okiSv1) oki1 <= okiS1;
      // (held under a save state's freeze, which the menu's pause is not)
      if (!io_ss_hold) begin
        outAcc <= (outNext >= 20'd960000) ? outNext - 20'd960000 : outNext;
        if (outNext >= 20'd960000) begin
          io_audio <= mixClamped;
          io_audio_valid <= 1'b1;
          ssgAcc <= 25'd0;
          ssgCnt <= 9'd0;
        end else if (PWR != 0 && ssgCnt != 9'd362) begin
          ssgAcc <= ssgAcc + {9'd0, ssg};
          ssgCnt <= ssgCnt + 9'd1;
        end
      end
      if (okiOverrun || ymOverrun)
        io_overrun <= 1'b1;
      if (ssWordW)
        case (ssWord)
          4'h4: ymL <= io_ss_d;
          4'h5: ymR <= io_ss_d;
          4'h6: oki0[19:16] <= io_ss_d[3:0];
          4'h7: oki0[15:0]  <= io_ss_d;
          4'h8: oki1[19:16] <= io_ss_d[3:0];
          4'h9: oki1[15:0]  <= io_ss_d;
          4'ha: outAcc[19:16] <= io_ss_d[3:0];
          4'hb: outAcc[15:0]  <= io_ss_d;
          4'hc: io_audio <= io_ss_d;
          4'hd: ssgAcc[24:16] <= io_ss_d[8:0];
          4'he: ssgAcc[15:0]  <= io_ss_d;
          4'hf: ssgCnt <= io_ss_d[8:0];
          default: ;
        endcase
    end
  end

  // ------------------------------------------------------ a save state's
  // Where it stands, and what the port reads
  assign io_ss_quiet = io_ss_park && zBoundary && !cenZ && !hold && ymQuiet && okiQuiet &&
                       cmdLine == {SYNC{1'b0}};
  always @* begin
    io_ss_q = 16'h0000;
    if (ssRam)                              io_ss_q = {ramEQ, ramOQ};
    else if (io_ss_addr[13:9] == 5'd1)      io_ss_q = okiSsQ;
    else if (io_ss_addr[13:9] == 5'd2)      io_ss_q = ymSsQ;
    else if (io_ss_addr[13:4] == 10'h060)   io_ss_q = zQ;
    else if (ssFifo)                        io_ss_q = {8'h00, fifoQ};
    else if (io_ss_addr[13:4] == 10'h061)
      case (ssWord)
        4'h0: io_ss_q = {lag, cnt, 5'd0};
        4'h1: io_ss_q = {bank, nmiPending, empty, wptr, 4'd0};
        4'h2: io_ss_q = {rptr, 11'd0};
        4'h3: io_ss_q = latch;
        4'h4: io_ss_q = ymL;
        4'h5: io_ss_q = ymR;
        4'h6: io_ss_q = {12'd0, oki0[19:16]};
        4'h7: io_ss_q = oki0[15:0];
        4'h8: io_ss_q = {12'd0, oki1[19:16]};
        4'h9: io_ss_q = oki1[15:0];
        4'ha: io_ss_q = {12'd0, outAcc[19:16]};
        4'hb: io_ss_q = outAcc[15:0];
        4'hc: io_ss_q = io_audio;
        4'hd: io_ss_q = {7'd0, ssgAcc[24:16]};
        4'he: io_ss_q = ssgAcc[15:0];
        4'hf: io_ss_q = {7'd0, ssgCnt};
        default: ;
      endcase
  end

  // The Z80 put back (above). Its PC and interrupt word are kept here: a
  // load writes them here, a save takes them from where it stands. The
  // other registers go straight to the core.
  localparam [2:0] Z_IDLE = 3'd0, Z_TAKE = 3'd1, Z_HALT = 3'd2, Z_FEED = 3'd3,
                   Z_BACK = 3'd4, Z_DONE = 3'd5;
  wire        ssZ   = io_ss_addr[13:4] == 10'h060;
  assign own     = io_ss_own && zSt == Z_IDLE;
  assign zOwn    = own;
  assign zFeedCe = zFeed && !(zPh == 2'd3 && zBoundary);
  assign zA      = zSt == Z_TAKE ? (zPh[0] ? 4'd4 : 4'd3) : (zSt == Z_HALT || zSt == Z_BACK) ? 4'd4 : io_ss_addr[3:0];
  assign zD      = zSt == Z_HALT ? (zMisc & ~16'h0004) : zSt == Z_BACK ? zMisc : io_ss_d;
  assign zWe     = zSt == Z_HALT || zSt == Z_BACK ||
                   (own && io_ss_we && ssZ && io_ss_addr[3:0] != 4'd3 && io_ss_addr[3:0] != 4'd4);
  always @(posedge clock) begin
    if (own && io_ss_we && ssZ && io_ss_addr[3:0] == 4'd3) zPc <= io_ss_d;
    if (own && io_ss_we && ssZ && io_ss_addr[3:0] == 4'd4) zMisc <= io_ss_d;
    if (reset) begin
      zSt <= Z_IDLE; zFeed <= 1'b0; io_ss_zdone <= 1'b0;
    end else
      case (zSt)
        Z_IDLE:
          if (io_ss_zgo) begin
            io_ss_zdone <= 1'b0; zPh <= 2'd0;
            zSt <= io_ss_zsave ? Z_TAKE : Z_HALT;
          end
        Z_TAKE: begin
          // where it stands: the PC, then the interrupt word
          if (!zPh[0]) zPc <= zQ; else zMisc <= zQ;
          zPh <= zPh + 2'd1;
          if (zPh[0]) begin zPh <= 2'd0; zSt <= Z_HALT; end
        end
        Z_HALT: begin
          // (its HALT let go while it runs the JP; interrupts held off)
          zFeed <= 1'b1; zSt <= Z_FEED;
        end
        Z_FEED: begin
          if (cenT) begin
            if (mc[1]) zPh <= 2'd1;
            if (mc[2]) zPh <= 2'd2;
            if (mc[0] && zPh == 2'd2) zPh <= 2'd3;
          end
          if (zPh == 2'd3 && zBoundary) begin zFeed <= 1'b0; zSt <= Z_BACK; end
        end
        Z_BACK: zSt <= Z_DONE;
        Z_DONE: begin io_ss_zdone <= 1'b1; zSt <= Z_IDLE; end
        default: zSt <= Z_IDLE;
      endcase
  end

  // ------------------------------------------------------------ the taps
  always @(posedge clock) begin
    dbg_act <= act && !isIack;
    dbg_acc <= take && !isIack;
    dbg_acc_io <= isIo;
    dbg_acc_wr <= isWrite;
    dbg_acc_m1 <= isM1;
    dbg_acc_addr <= A;
    dbg_acc_data <= isWrite ? dout : di;
    dbg_acc_late <= actLate;
    if (act)
      dbg_acc_time <= stime - {32'd0, actLate};
  end
endmodule

`default_nettype wire
