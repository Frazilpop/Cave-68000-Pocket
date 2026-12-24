// SPDX-License-Identifier: GPL-3.0-or-later
//
// Cave 68000 for Analogue Pocket: the Yamaha YM2203 (OPN) of Power Instinct
// 2's and Gogetsuji Legends' sound board, written to MAME's model of the
// chip – ymfm's ym2203 (ymfm_opn.cpp, ymfm_fm.ipp, ymfm_ssg.cpp) – so that it
// plays what MAME plays, sample for sample. It is YM2151.sv's engine on the
// OPN's three channels, one operator at a time on a fast clock, and the SSG
// (a YM2149) beside it.
//
// After ymfm, where the OPN is not the OPM:
//   * a channel's block and F-number are written as a pair, the high byte
//     held in a latch until the low byte comes; with register 27's top bits
//     set, channel 3's first three operators have pairs of their own;
//   * the phase step is the F-number shifted by the block, then DT1, kept to
//     17 bits, then MUL; the key code's low bit comes from the F-number;
//   * SSG-EG: past half way down an operator's envelope is held, repeated or
//     turned over, as register 90's low bits say, and falls four times as
//     fast; turned over, its attenuation is 0x200 less itself;
//   * no LFO, no noise in the FM; one output, the three channels' sum, then
//     the DAC's 10.3 floating point (roundtrip_fp);
//   * the prescaler, by the address alone: 2D is 6, 2E is 3 (both games' Z80
//     write the two at their start, and so run at 3), 2F, 2, is not here. At
//     3 an FM sample every 36 phiM clocks, an SSG sample every 8, busy for 96
//     after a data write, timer A 36 x (1024 - TA) clocks, timer B 36 x 16 x
//     (256 - TB) less the samples made mod 16; at 6, which it wakes with,
//     twice all of those;
//   * the SSG's I/O ports have nothing on them and read 0 as inputs.
//
// The SSG's three voices are clocked together. ymfm at MAME's setting puts
// the chip out at 333,333 Hz, two of its samples to three of the SSG's, and
// so clocks the SSG twice on phiM clock 0 and once on 12 of every 24 (which
// are the clocks a write to it must be ordered against), then spreads the
// three over the 24 evenly; with the prescaler at 6, on 0, 12 and 24 of
// every 48. So here: io_ssg takes them at 0, 8 and 16 (0, 16 and 32), a
// clock or two late, the sum of the three voices.
//
// A save state reads and writes the chip a 16-bit word at a time while it
// stands between samples (io_ss_quiet) and the board owns it (io_ss_own, the
// clocks held): each operator's registers and state at 8 x its slot
// (0x000-0x07f), each channel's at 0x100 + 8 x the channel, the F-number
// pairs at 0x120-0x127, the SSG's registers at 0x130-0x137, the chip's own
// words at 0x140 (the list at io_ss_q). A word written lands a clock after
// the strobe; a write has none of a register write's side effects.
//
// An FM sample is begun on every 36th (72nd) phiM clock (cen). A write that comes
// while one is being made waits in a queue until it is done, so it lands on
// the sample MAME lands it on; the timers' registers (24-27) and the SSG's
// take a write at once. A sample takes under 130 clocks: the board gives it
// 288 (8 a phiM clock).
//
// The tables (sine, power, phase step, envelope increment, detune) are
// ymfm's, which carries this licence:
//
//   BSD 3-Clause License
//
//   Copyright (c) 2021, Aaron Giles
//   All rights reserved.
//
//   Redistribution and use in source and binary forms, with or without
//   modification, are permitted provided that the following conditions are
//   met:
//
//   1. Redistributions of source code must retain the above copyright
//      notice, this list of conditions and the following disclaimer.
//
//   2. Redistributions in binary form must reproduce the above copyright
//      notice, this list of conditions and the following disclaimer in the
//      documentation and/or other materials provided with the distribution.
//
//   3. Neither the name of the copyright holder nor the names of its
//      contributors may be used to endorse or promote products derived from
//      this software without specific prior written permission.
//
//   THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS
//   IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
//   TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A
//   PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
//   HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
//   SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED
//   TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
//   PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
//   LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
//   NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
//   SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

module YM2203 #(
  parameter integer TSCALE = 1          // cen_t pulses to a phiM clock
) (
  input                    clock,
  input                    reset,
  input                    cen,         // phiM, the chip's clock
  input                    cen_t,       // counts the timers and the busy flag
  input                    io_wr,
  input                    io_a0,
  input             [7:0]  io_din,
  output            [7:0]  io_dout,     // the status, or (a0 = 1) the SSG register addressed
  output                   io_irq,
  output reg               io_sample,   // io_fm is a new sample
  output reg signed [15:0] io_fm,
  output reg        [15:0] io_ssg,      // the SSG's three voices' sum, held
  output                   io_tmr_a_arm,  // timer A running, its flag enabled: it will raise IRQ
  output            [23:0] io_tmr_a_cnt,  //   on the io_tmr_a_cnt-th cen_t from now (this clock's the first)
  output                   io_tmr_b_arm,  // timer B the same
  output            [23:0] io_tmr_b_cnt,
  output reg               io_overrun,  // a sample due before the last was done, or the queue full
  // a save state's port (above)
  output                   io_ss_quiet,
  input                    io_ss_own,
  input             [8:0]  io_ss_addr,
  input                    io_ss_we,
  input            [15:0]  io_ss_d,
  output reg       [15:0]  io_ss_q
);
  localparam integer TK = 36 * TSCALE;  // cen_t pulses in an FM sample, the prescaler at 3

  localparam [1:0] EG_ATT = 2'd0, EG_DEC = 2'd1, EG_SUS = 2'd2, EG_REL = 2'd3;

  localparam [3:0] S_INIT = 4'd0,  S_IDLE = 4'd1,  S_BEGIN = 4'd2,
                   S_C0   = 4'd3,  S_C1   = 4'd4,  S_C2 = 4'd5,  S_C3 = 4'd6,  S_C4 = 4'd7,
                   S_C5   = 4'd8,
                   S_O0   = 4'd9,  S_O1   = 4'd10, S_O2 = 4'd11, S_O3 = 4'd12,
                   S_FIN  = 4'd13;

  // ---------------------------------------------------------------- registers
  reg  [7:0] addr;
  reg        pre6;                      // the prescaler: 6, else 3
  reg  [7:0] rTaHi, rTb, rMode;
  reg  [1:0] rTaLo;
  // the operators', at {30, 40 ... 90}'s low nibble: the slot
  (* ramstyle = "MLAB" *)
  reg  [6:0] rDtMul [0:15];             // 30: DT1 6:4, MUL 3:0
  (* ramstyle = "MLAB" *)
  reg  [6:0] rTl    [0:15];             // 40
  (* ramstyle = "MLAB" *)
  reg  [7:0] rKsAr  [0:15];             // 50: KS 7:6, AR 4:0
  (* ramstyle = "MLAB" *)
  reg  [4:0] rD1r   [0:15];             // 60
  (* ramstyle = "MLAB" *)
  reg  [4:0] rD2r   [0:15];             // 70
  (* ramstyle = "MLAB" *)
  reg  [7:0] rD1lRr [0:15];             // 80: D1L 7:4, RR 3:0
  (* ramstyle = "MLAB" *)
  reg  [3:0] rSsgEg [0:15];             // 90: enable 3, mode 2:0
  reg  [5:0] rFbCon [0:3];              // b0: FB 5:3, CON 2:0
  reg  [5:0] fLatch, fLatch3;           // a4-a6 and ac-ae, until the low byte comes
  reg [15:0] liveN;                     // key-on bits: written
  reg  [3:0] liveC;                     // and CSM's, channel 3's four operators
  reg        modified;

  // each operator: {key, turned over, state, attenuation, phase}
  (* ramstyle = "MLAB" *)
  reg [33:0] ost [0:15];

  // ------------------------------------------------------------ engine state
  reg  [3:0] st;
  reg  [1:0] c;                         // channel
  reg  [1:0] i;                         // operator of the channel, in ymfm's order
  wire [3:0] slot = {i[0], i[1], c};
  wire       fmTick;
  reg  [3:0] initSlot;
  reg  [6:0] pc;                        // phiM clocks, mod 72
  reg        due;
  reg  [3:0] total;                     // samples begun, mod 16

  assign     fmTick = cen && (pc == 7'd0 || (!pre6 && pc == 7'd36));

  // ------------------------------------------------- a save state's words
  // the write a clock after the strobe, when the arrays' registered reads
  // are those of its address
  reg        ssW;
  reg  [8:0] ssA;
  reg [15:0] ssD;
  always @(posedge clock) begin
    ssW <= io_ss_own & io_ss_we;
    ssA <= io_ss_addr;
    ssD <= io_ss_d;
  end
  wire       ssOpW   = ssW && ssA[8:7] == 2'b00;       // an operator's words
  wire       ssChW   = ssW && ssA[8:5] == 4'b1000;     // a channel's
  wire       ssSsgW  = ssW && ssA[8:3] == 6'b100110;   // the SSG's registers, 0x130
  wire       ssChipW = ssW && ssA[8:5] == 4'b1010;     // the chip's, 0x140
  wire [2:0] ssK     = ssA[2:0];

  // ------------------------------------------------------- the write queue
  reg [15:0] q [0:3];
  reg  [1:0] qWr, qRd;
  reg  [2:0] qCnt;
  wire       wrData   = io_wr & io_a0;
  wire       timerReg = addr[7:2] == 6'b001001;        // 24-27
  wire       ssgReg   = addr[7:4] == 4'h0;
  wire       push     = wrData & ~timerReg & ~ssgReg;
  wire       apply    = st == S_IDLE && qCnt != 3'd0;
  wire       start    = st == S_IDLE && due && qCnt == 3'd0;
  wire [7:0] wa       = q[qRd][15:8];
  wire [7:0] wd       = q[qRd][7:0];

  always @(posedge clock) begin
    if (push) q[qWr] <= {addr, io_din};
    if (reset) begin
      qWr <= 2'd0; qRd <= 2'd0; qCnt <= 3'd0;
    end else begin
      if (push) qWr <= qWr + 2'd1;
      if (apply) qRd <= qRd + 2'd1;
      qCnt <= qCnt + {2'd0, push} - {2'd0, apply};
    end
  end

  // ------------------------------------------------- timers, busy and status
  reg [19:0] cntA, cntB;
  reg        runA, runB, flagA, flagB, csmPend;
  reg  [9:0] busyCnt;
  wire        wrMode = wrData && addr == 8'h27;
  wire [10:0] perA  = 11'd1024 - {1'b0, rTaHi, rTaLo};
  wire [12:0] perB  = {1'b0, 8'd255 - rTb, 4'd0} + 13'd16;  // 16 x (256 - TB)
  wire [19:0] loadA = 20'(perA * TK) << pre6;
  wire [19:0] loadB = 20'((perB - (wrMode ? {9'd0, total} : 13'd0)) * TK) << pre6;
  wire        expA  = cen_t && runA && cntA == 20'd1;
  wire        expB  = cen_t && runB && cntB == 20'd1;
  wire        busy  = busyCnt > 10'd1 || (busyCnt == 10'd1 && !cen_t);
  wire  [7:0] status = {busy, 5'd0, flagB | (expB & rMode[3]), flagA | (expA & rMode[2])};
  wire  [7:0] ssgDout;
  assign io_dout = io_a0 ? ssgDout : status;
  assign io_irq  = flagA | flagB;
  assign io_tmr_a_arm = runA & rMode[2];
  assign io_tmr_a_cnt = {4'd0, cntA};
  assign io_tmr_b_arm = runB & rMode[3];
  assign io_tmr_b_cnt = {4'd0, cntB};

  always @(posedge clock) begin
    if (reset) begin
      rTaHi <= 8'd0; rTaLo <= 2'd0; rTb <= 8'd0; rMode <= 8'd0;
      runA <= 1'b0; runB <= 1'b0; flagA <= 1'b0; flagB <= 1'b0; csmPend <= 1'b0;
      cntA <= 20'd0; cntB <= 20'd0; busyCnt <= 10'd0;
    end else begin
      if (wrData) busyCnt <= 10'(96 * TSCALE) << pre6;
      else if (cen_t && busyCnt != 10'd0) busyCnt <= busyCnt - 10'd1;

      if (expA) begin
        if (rMode[2]) flagA <= 1'b1;
        if (rMode[7:6] == 2'd2) csmPend <= 1'b1;
        cntA <= loadA;
      end else if (cen_t && runA) cntA <= cntA - 20'd1;
      if (expB) begin
        if (rMode[3]) flagB <= 1'b1;
        cntB <= loadB;
      end else if (cen_t && runB) cntB <= cntB - 20'd1;
      if (st == S_IDLE && csmPend) csmPend <= 1'b0;

      if (wrData && addr == 8'h24) rTaHi <= io_din;
      if (wrData && addr == 8'h25) rTaLo <= io_din[1:0];
      if (wrData && addr == 8'h26) rTb   <= io_din;
      if (wrMode) begin
        // engine_mode_write: the flags reset, then timer B, then timer A
        rMode <= io_din;
        if (io_din[5]) flagB <= 1'b0;
        if (io_din[4]) flagA <= 1'b0;
        if (io_din[1] && !runB) begin
          runB <= 1'b1;
          cntB <= loadB;
        end else if (!io_din[1]) runB <= 1'b0;
        if (io_din[0] && !runA) begin
          runA <= 1'b1;
          cntA <= loadA;
        end else if (!io_din[0]) runA <= 1'b0;
      end

      if (ssChipW)
        case (ssA[4:0])
          5'd0:  rTaHi <= ssD[7:0];
          5'd1:  begin rTb <= ssD[15:8]; rMode <= ssD[7:0]; end
          5'd2:  begin
                   rTaLo <= ssD[15:14]; runA <= ssD[13]; runB <= ssD[12];
                   flagA <= ssD[11]; flagB <= ssD[10]; busyCnt <= ssD[9:0];
                 end
          5'd3:  cntA[15:0] <= ssD;
          5'd4:  cntB[15:0] <= ssD;
          5'd5:  begin cntA[19:16] <= ssD[7:4]; cntB[19:16] <= ssD[3:0]; end
          default: ;
        endcase
    end
  end

  // ----------------------------------------------------------------- the SSG
  // (ymfm_ssg.cpp: ssg_engine::clock, then ::output, on one clock)
  reg  [7:0]  sReg [0:15];
  reg  [11:0] tCnt [0:2];
  reg  [2:0]  tState;
  reg  [15:0] eCnt;
  reg  [5:0]  eState;                   // steps, 32 the end of a held shape
  reg  [6:0]  nCnt;
  reg  [16:0] nLfsr;
  reg  [5:0]  pcS;                      // phiM clocks, mod 48
  reg         ssgDue, ssgTwo;           // a step due; and another after it
  reg  [15:0] ssgSum;
  reg         ssgOut;
  integer     n;

  wire        wrSsg = wrData && ssgReg;
  assign ssgDout = !ssgReg || (addr[3:0] == 4'he && !sReg[7][6]) || (addr[3:0] == 4'hf && !sReg[7][7]) ?
                   8'h00 : sReg[addr[3:0]];

  function [13:0] amplitude(input [4:0] v);
    case (v)
      5'd0: amplitude = 14'd0;      5'd1: amplitude = 14'd32;     5'd2: amplitude = 14'd78;
      5'd3: amplitude = 14'd141;    5'd4: amplitude = 14'd178;    5'd5: amplitude = 14'd222;
      5'd6: amplitude = 14'd262;    5'd7: amplitude = 14'd306;    5'd8: amplitude = 14'd369;
      5'd9: amplitude = 14'd441;    5'd10: amplitude = 14'd509;   5'd11: amplitude = 14'd585;
      5'd12: amplitude = 14'd701;   5'd13: amplitude = 14'd836;   5'd14: amplitude = 14'd965;
      5'd15: amplitude = 14'd1112;  5'd16: amplitude = 14'd1334;  5'd17: amplitude = 14'd1595;
      5'd18: amplitude = 14'd1853;  5'd19: amplitude = 14'd2146;  5'd20: amplitude = 14'd2576;
      5'd21: amplitude = 14'd3081;  5'd22: amplitude = 14'd3576;  5'd23: amplitude = 14'd4135;
      5'd24: amplitude = 14'd5000;  5'd25: amplitude = 14'd6006;  5'd26: amplitude = 14'd7023;
      5'd27: amplitude = 14'd8155;  5'd28: amplitude = 14'd9963;  5'd29: amplitude = 14'd11976;
      5'd30: amplitude = 14'd14132; default: amplitude = 14'd16382;
    endcase
  endfunction

  // the tones
  wire [12:0] tNext [0:2];
  wire [2:0]  tTurn, tStateN;
  genvar g;
  generate
    for (g = 0; g < 3; g = g + 1) begin : tones
      assign tNext[g]   = {1'b0, tCnt[g]} + 13'd1;
      assign tTurn[g]   = tNext[g] >= {1'b0, sReg[2*g+1][3:0], sReg[2*g]};
      assign tStateN[g] = tState[g] ^ tTurn[g];
    end
  endgenerate
  // the noise
  wire [6:0]  nNext  = nCnt + 7'd1;
  wire        nTurn  = nNext[6:1] >= {1'b0, sReg[6][4:0]} && nNext != 7'd1;
  wire [16:0] nLfsrN = nTurn ? {nLfsr[0] ^ nLfsr[3], nLfsr[16:1]} : nLfsr;
  // the envelope: {continue, attack, alternate, hold}
  wire [3:0]  shape  = sReg[13][3:0];
  wire        eTurn  = {1'b0, eCnt} + 17'd1 >= {1'b0, sReg[12], sReg[11]};
  wire        eHold  = shape[0] || !shape[3];
  wire [5:0]  eStateN = !eTurn ? eState : eHold && eState[5] ? 6'd32 : eState + 6'd1;
  wire        eUp    = shape[2] ^ (shape[1] & eStateN[5]);
  wire [4:0]  eVol   = eHold && eStateN[5] ? {5{(shape[2] ^ shape[1]) & shape[3]}} : eStateN[4:0] ^ {5{!eUp}};
  // the voices
  wire [13:0] amp [0:2];
  generate
    for (g = 0; g < 3; g = g + 1) begin : voices
      wire on = (sReg[7][3+g] | nLfsrN[0]) & (sReg[7][g] | tStateN[g]);
      assign amp[g] = amplitude(!on ? 5'd0 : sReg[8+g][4] ? eVol :
                                {sReg[8+g][3:0], |sReg[8+g][3:0]});
    end
  endgenerate

  wire        ssgTick  = cen && (pcS == 6'd0 || pcS == 6'd12 || pcS == 6'd24 || (!pre6 && pcS == 6'd36));
  wire        ssgTick2 = cen && !pre6 && (pcS == 6'd0 || pcS == 6'd24);
  wire        ssgTake  = cen && (pre6 ? pcS == 6'd1 || pcS == 6'd16 || pcS == 6'd32 :
                                 pcS == 6'd8 || pcS == 6'd16 || pcS == 6'd32 || pcS == 6'd40);
  always @(posedge clock) begin
    if (reset) begin
      for (n = 0; n < 16; n = n + 1) sReg[n] <= 8'd0;
      for (n = 0; n < 3; n = n + 1) tCnt[n] <= 12'd0;
      tState <= 3'd0; eCnt <= 16'd0; eState <= 6'd0; nCnt <= 7'd0; nLfsr <= 17'd1;
      pcS <= 6'd0; ssgDue <= 1'b0; ssgTwo <= 1'b0; ssgSum <= 16'd0; ssgOut <= 1'b0; io_ssg <= 16'd0;
    end else begin
      if (cen) pcS <= pcS == 6'd47 ? 6'd0 : pcS + 6'd1;
      ssgTwo <= ssgTick2;
      ssgDue <= ssgTick || ssgTwo;      // (a write on the tick's clock is in by the next)
      ssgOut <= ssgTake || ssgTwo;      // (the first of two is out as the second is made)
      if (ssgOut) io_ssg <= ssgSum;
      if (ssgDue) begin
        for (n = 0; n < 3; n = n + 1) tCnt[n] <= tTurn[n] ? 12'd0 : tNext[n][11:0];
        tState <= tStateN;
        nCnt <= nTurn ? 7'd0 : nNext;
        nLfsr <= nLfsrN;
        eCnt <= eTurn ? 16'd0 : eCnt + 16'd1;
        eState <= eStateN;
        ssgSum <= {2'd0, amp[0]} + {2'd0, amp[1]} + {2'd0, amp[2]};
      end
      if (wrSsg) begin
        sReg[addr[3:0]] <= io_din;
        if (addr[3:0] == 4'hd) eState <= 6'd0;
      end

      if (ssSsgW) {sReg[{ssK, 1'b0}], sReg[{ssK, 1'b1}]} <= ssD;
      if (ssChipW)
        case (ssA[4:0])
          5'd16: begin tState <= ssD[14:12]; tCnt[0] <= ssD[11:0]; end
          5'd17: tCnt[1] <= ssD[11:0];
          5'd18: tCnt[2] <= ssD[11:0];
          5'd19: eCnt <= ssD;
          5'd20: begin eState <= ssD[13:8]; nCnt <= ssD[6:0]; end
          5'd21: nLfsr[15:0] <= ssD;
          5'd22: begin nLfsr[16] <= ssD[6]; pcS <= ssD[5:0]; end
          5'd23: ssgSum <= ssD;
          5'd24: io_ssg <= ssD;
          default: ;
        endcase
    end
  end

  // ----------------------------------------------------------------- tables
  function [5:0] effRate(input [5:0] raw, input [4:0] ksr);
    reg [6:0] s;
    begin
      s = {1'b0, raw} + {2'b0, ksr};
      effRate = raw == 6'd0 ? 6'd0 : s > 7'd63 ? 6'd63 : s[5:0];
    end
  endfunction

  function [31:0] incRow(input [5:0] rate);
    case (rate)
      6'd0: incRow = 32'h00000000;
      6'd1: incRow = 32'h00000000;
      6'd2: incRow = 32'h10101010;
      6'd3: incRow = 32'h10101010;
      6'd4: incRow = 32'h10101010;
      6'd5: incRow = 32'h10101010;
      6'd6: incRow = 32'h11101110;
      6'd7: incRow = 32'h11101110;
      6'd8: incRow = 32'h10101010;
      6'd9: incRow = 32'h10111010;
      6'd10: incRow = 32'h11101110;
      6'd11: incRow = 32'h11111110;
      6'd12: incRow = 32'h10101010;
      6'd13: incRow = 32'h10111010;
      6'd14: incRow = 32'h11101110;
      6'd15: incRow = 32'h11111110;
      6'd16: incRow = 32'h10101010;
      6'd17: incRow = 32'h10111010;
      6'd18: incRow = 32'h11101110;
      6'd19: incRow = 32'h11111110;
      6'd20: incRow = 32'h10101010;
      6'd21: incRow = 32'h10111010;
      6'd22: incRow = 32'h11101110;
      6'd23: incRow = 32'h11111110;
      6'd24: incRow = 32'h10101010;
      6'd25: incRow = 32'h10111010;
      6'd26: incRow = 32'h11101110;
      6'd27: incRow = 32'h11111110;
      6'd28: incRow = 32'h10101010;
      6'd29: incRow = 32'h10111010;
      6'd30: incRow = 32'h11101110;
      6'd31: incRow = 32'h11111110;
      6'd32: incRow = 32'h10101010;
      6'd33: incRow = 32'h10111010;
      6'd34: incRow = 32'h11101110;
      6'd35: incRow = 32'h11111110;
      6'd36: incRow = 32'h10101010;
      6'd37: incRow = 32'h10111010;
      6'd38: incRow = 32'h11101110;
      6'd39: incRow = 32'h11111110;
      6'd40: incRow = 32'h10101010;
      6'd41: incRow = 32'h10111010;
      6'd42: incRow = 32'h11101110;
      6'd43: incRow = 32'h11111110;
      6'd44: incRow = 32'h10101010;
      6'd45: incRow = 32'h10111010;
      6'd46: incRow = 32'h11101110;
      6'd47: incRow = 32'h11111110;
      6'd48: incRow = 32'h11111111;
      6'd49: incRow = 32'h21112111;
      6'd50: incRow = 32'h21212121;
      6'd51: incRow = 32'h22212221;
      6'd52: incRow = 32'h22222222;
      6'd53: incRow = 32'h42224222;
      6'd54: incRow = 32'h42424242;
      6'd55: incRow = 32'h44424442;
      6'd56: incRow = 32'h44444444;
      6'd57: incRow = 32'h84448444;
      6'd58: incRow = 32'h84848484;
      6'd59: incRow = 32'h88848884;
      6'd60: incRow = 32'h88888888;
      6'd61: incRow = 32'h88888888;
      6'd62: incRow = 32'h88888888;
      6'd63: incRow = 32'h88888888;
      default: incRow = 32'h0;
    endcase
  endfunction

  function [14:0] dtRow(input [4:0] keycode);
    case (keycode)
      5'd0: dtRow = {5'd2, 5'd1, 5'd0};
      5'd1: dtRow = {5'd2, 5'd1, 5'd0};
      5'd2: dtRow = {5'd2, 5'd1, 5'd0};
      5'd3: dtRow = {5'd2, 5'd1, 5'd0};
      5'd4: dtRow = {5'd2, 5'd2, 5'd1};
      5'd5: dtRow = {5'd3, 5'd2, 5'd1};
      5'd6: dtRow = {5'd3, 5'd2, 5'd1};
      5'd7: dtRow = {5'd3, 5'd2, 5'd1};
      5'd8: dtRow = {5'd4, 5'd2, 5'd1};
      5'd9: dtRow = {5'd4, 5'd3, 5'd1};
      5'd10: dtRow = {5'd4, 5'd3, 5'd1};
      5'd11: dtRow = {5'd5, 5'd3, 5'd1};
      5'd12: dtRow = {5'd5, 5'd4, 5'd2};
      5'd13: dtRow = {5'd6, 5'd4, 5'd2};
      5'd14: dtRow = {5'd6, 5'd4, 5'd2};
      5'd15: dtRow = {5'd7, 5'd5, 5'd2};
      5'd16: dtRow = {5'd8, 5'd5, 5'd2};
      5'd17: dtRow = {5'd8, 5'd6, 5'd3};
      5'd18: dtRow = {5'd9, 5'd6, 5'd3};
      5'd19: dtRow = {5'd10, 5'd7, 5'd3};
      5'd20: dtRow = {5'd11, 5'd8, 5'd4};
      5'd21: dtRow = {5'd12, 5'd8, 5'd4};
      5'd22: dtRow = {5'd13, 5'd9, 5'd4};
      5'd23: dtRow = {5'd14, 5'd10, 5'd5};
      5'd24: dtRow = {5'd16, 5'd11, 5'd5};
      5'd25: dtRow = {5'd17, 5'd12, 5'd6};
      5'd26: dtRow = {5'd19, 5'd13, 5'd6};
      5'd27: dtRow = {5'd20, 5'd14, 5'd7};
      5'd28: dtRow = {5'd22, 5'd16, 5'd8};
      5'd29: dtRow = {5'd22, 5'd16, 5'd8};
      5'd30: dtRow = {5'd22, 5'd16, 5'd8};
      5'd31: dtRow = {5'd22, 5'd16, 5'd8};
      default: dtRow = 15'h0;
    endcase
  endfunction

  wire [7:0]  sinAddr, powAddr;
  wire [11:0] sinQ;
  wire [9:0]  powQ;
  CaveFmTables tables (
    .clock (clock), .sinAddr (sinAddr), .sinQ (sinQ), .powAddr (powAddr), .powQ (powQ)
  );

  // ------------------------------------------- operator registers and state
  wire       opWe = st == S_INIT || (apply && wa[7:4] >= 4'h3 && wa[7:4] <= 4'h9);
  wire [3:0] opWa = st == S_INIT ? initSlot : wa[3:0];
  wire [7:0] opWd = st == S_INIT ? 8'd0 : wd;
  wire [3:0] opWf = wa[7:4];
  reg  [6:0] qDtMul, qTl;
  reg  [7:0] qKsAr, qD1lRr;
  reg  [4:0] qD1r, qD2r;
  reg  [3:0] qSsgEg;
  reg [33:0] qOst;
  reg        ostWe;
  reg  [3:0] ostWa;
  reg [33:0] ostWd;

  // (a save state's at its slot while it owns the chip)
  wire       own    = io_ss_own;
  wire       opAll  = st == S_INIT;
  wire [3:0] rdSlot = own ? io_ss_addr[6:3] : slot;
  wire [3:0] wSlot  = own ? ssA[6:3] : opWa;
  wire       weDtMul = own ? ssOpW && ssK == 3'd0 : opWe && (opAll || opWf == 4'h3);
  wire       weTl    = own ? ssOpW && ssK == 3'd0 : opWe && (opAll || opWf == 4'h4);
  wire       weKsAr  = own ? ssOpW && ssK == 3'd1 : opWe && (opAll || opWf == 4'h5);
  wire       weD1r   = own ? ssOpW && ssK == 3'd1 : opWe && (opAll || opWf == 4'h6);
  wire       weD2r   = own ? ssOpW && ssK == 3'd2 : opWe && (opAll || opWf == 4'h7);
  wire       weD1lRr = own ? ssOpW && ssK == 3'd2 : opWe && (opAll || opWf == 4'h8);
  wire       weSsgEg = own ? ssOpW && ssK == 3'd4 : opWe && (opAll || opWf == 4'h9);
  wire       weOst   = own ? ssOpW && (ssK == 3'd3 || ssK == 3'd4 || ssK == 3'd5) : ostWe;
  wire [3:0] waOst   = own ? ssA[6:3] : ostWa;
  wire [33:0] wdOst  = !own ? ostWd :
                       ssK == 3'd3 ? {ssD[13:0], qOst[19:0]} :
                       ssK == 3'd4 ? {qOst[33:20], ssD[3:0], qOst[15:0]} :
                                     {qOst[33:16], ssD};
  always @(posedge clock) begin
    if (weDtMul) rDtMul[wSlot] <= own ? ssD[14:8]  : opWd[6:0];
    if (weTl)    rTl   [wSlot] <= own ? ssD[6:0]   : opWd[6:0];
    if (weKsAr)  rKsAr [wSlot] <= own ? ssD[15:8]  : opWd;
    if (weD1r)   rD1r  [wSlot] <= own ? ssD[4:0]   : opWd[4:0];
    if (weD2r)   rD2r  [wSlot] <= own ? ssD[12:8]  : opWd[4:0];
    if (weD1lRr) rD1lRr[wSlot] <= own ? ssD[7:0]   : opWd;
    if (weSsgEg) rSsgEg[wSlot] <= own ? ssD[15:12] : opWd[3:0];
    qDtMul <= rDtMul[rdSlot];
    qTl    <= rTl   [rdSlot];
    qKsAr  <= rKsAr [rdSlot];
    qD1r   <= rD1r  [rdSlot];
    qD2r   <= rD2r  [rdSlot];
    qD1lRr <= rD1lRr[rdSlot];
    qSsgEg <= rSsgEg[rdSlot];
    if (weOst) ost[waOst] <= wdOst;
    qOst <= ost[rdSlot];
  end

  // ------------------------------------------------------ engine registers
  reg  [1:0] ecl;
  reg [13:0] ech;
  reg        envTick;
  reg [12:0] pcnt;
  reg        prep;
  reg        multi;                     // channel 3's operators on their own pairs
  reg  [2:0] active;
  reg        actAcc;
  reg signed [18:0] acc;

  // the operator being clocked
  reg  [5:0] rA, rD, rS, rR;            // effective rates
  reg  [9:0] sus;
  reg signed [5:0] det;
  reg  [4:0] mulx;
  reg  [3:0] sg;                        // SSG-EG: enable, mode
  reg [16:0] base;
  reg        s1Key, s1Inv, s2Inv;
  reg  [1:0] s1State, s2State, s3State;
  reg  [9:0] s1Att, s2Att, s3Att;
  reg [19:0] s1Phase, s2Phase;
  reg  [5:0] s3Rate;
  reg  [3:0] s3Inc;
  reg        s3Do;
  reg  [9:0] s4Att;
  reg [21:0] step;

  // the channel's four operators, for the output
  reg  [9:0] phx  [0:3];
  reg  [9:0] attx [0:3];                // the attenuation heard, turned over or not
  reg        offx [0:3];                // the envelope's own past the quiet mark
  reg  [6:0] tlx  [0:3];
  reg signed [13:0] opo [0:3];
  reg        sign, quiet;
  reg  [9:0] envT;
  reg  [4:0] xsh;

  // ---------------------------------------------- the channels' records
  // the F-number pairs, {block, F-number}: a channel's at {0, channel}, the
  // three of channel 3's operators at {1, 0-2}
  wire       own3   = multi && c == 2'd2 && i != 2'd3;
  wire [1:0] pair3  = i == 2'd0 ? 2'd1 : i == 2'd1 ? 2'd2 : 2'd0;
  wire       fnLow  = apply && wa[7:4] == 4'ha && !wa[2] && wa[1:0] != 2'd3;
  wire [13:0] bf;
  CaveVoiceRam #(.WIDTH (14)) fnRam (
    .clock (clock),
    .reset (reset),
    .addr  (own ? io_ss_addr[2:0] : st == S_IDLE ? {wa[3], wa[1:0]} : own3 ? {1'b1, pair3} : {1'b0, c}),
    .we    (own ? io_ss_we && io_ss_addr[8:3] == 6'b100100 : fnLow),
    .wd    (own ? io_ss_d[13:0] : {wa[3] ? fLatch3 : fLatch, wd}),
    .rd    (bf)
  );
  // each channel's feedback, fb0, fb1 and fbin
  wire [41:0] fbQ;
  wire signed [13:0] fb0  = fbQ[41:28];
  wire signed [13:0] fb1  = fbQ[27:14];
  wire signed [13:0] fbin = fbQ[13:0];
  wire signed [13:0] oVal;
  wire       ssFbW = io_ss_we && io_ss_addr[8:5] == 4'b1000;
  CaveVoiceRam #(.WIDTH (42), .ADDR_WIDTH (2)) fbRam (
    .clock (clock),
    .reset (reset),
    .addr  (own ? io_ss_addr[4:3] : c),
    .we    (own ? ssFbW && (io_ss_addr[2:0] == 3'd2 || io_ss_addr[2:0] == 3'd3 || io_ss_addr[2:0] == 3'd4) :
            (st == S_C0 && i == 2'd0) || (st == S_O2 && i == 2'd0 && active[c])),
    .wd    (own ? (io_ss_addr[2:0] == 3'd2 ? {io_ss_d[13:0], fbQ[27:0]} :
                   io_ss_addr[2:0] == 3'd3 ? {fbQ[41:28], io_ss_d[13:0], fbQ[13:0]} :
                                             {fbQ[41:14], io_ss_d[13:0]}) :
            st == S_C0 ? {fb1, fbin, fbin} : {fb0, fb1, oVal}),
    .rd    (fbQ)
  );
  wire [2:0] fbk = rFbCon[c][5:3];
  wire [2:0] alg = rFbCon[c][2:0];

  // ----------------------------------------------- combinational: clocking
  wire [2:0] blk     = bf[13:11];
  wire       kcLow   = bf[10] ? |bf[9:7] : &bf[9:7];
  wire [4:0] keycode = {bf[13:10], kcLow};
  wire [4:0] ksr     = keycode >> (~qKsAr[7:6]);
  wire [5:0] cA      = effRate({qKsAr[4:0], 1'b0}, ksr);
  wire [5:0] cD      = effRate({qD1r, 1'b0}, ksr);
  wire [5:0] cS      = effRate({qD2r, 1'b0}, ksr);
  wire [5:0] cR      = effRate({qD1lRr[3:0], 2'b10}, ksr);
  wire [3:0] d1l     = qD1lRr[7:4];
  wire [14:0] dtr    = dtRow(keycode);
  wire [4:0] dtMag   = qDtMul[5:4] == 2'd0 ? 5'd0 : qDtMul[5:4] == 2'd1 ? dtr[4:0] :
                       qDtMul[5:4] == 2'd2 ? dtr[9:5] : dtr[14:10];
  wire signed [5:0] cDet = qDtMul[6] ? -$signed({1'b0, dtMag}) : $signed({1'b0, dtMag});

  // prepare: the key state clocked
  wire       keyNow = liveN[slot] | (c == 2'd2 && liveC[i]);
  reg        pKey, pInv;
  reg  [1:0] pState;
  reg  [9:0] pAtt;
  reg [19:0] pPhase;
  always @* begin
    pKey = qOst[33]; pInv = qOst[32]; pState = qOst[31:30]; pAtt = qOst[29:20]; pPhase = qOst[19:0];
    if (prep && keyNow != qOst[33]) begin
      pKey = keyNow;
      if (keyNow) begin
        if (pState != EG_ATT) begin
          pState = EG_ATT;
          pInv = qSsgEg[3] & qSsgEg[2];
          pPhase = 20'd0;
          if (cA >= 6'd62) pAtt = 10'd0;
        end
      end else if (pState != EG_REL) begin
        pState = EG_REL;
        if (pInv) pAtt = 10'h200 - pAtt;
        pInv = 1'b0;
      end
    end
  end
  wire pActive = pState != EG_REL || pAtt < 10'h380;

  // SSG-EG (fm_operator::clock_ssg_eg_state)
  reg        gInv;
  reg  [1:0] gState;
  reg  [9:0] gAtt;
  reg [19:0] gPhase;
  always @* begin
    gInv = s1Inv; gState = s1State; gAtt = s1Att; gPhase = s1Phase;
    if (!sg[3]) gInv = 1'b0;
    else if (s1Att[9]) begin
      if (sg[0]) begin
        gInv = sg[2] ^ sg[1];
        if (s1State != EG_ATT) gAtt = gInv ? 10'h200 : 10'h3ff;
      end else begin
        gInv = s1Inv ^ sg[1];
        if (s1State == EG_DEC || s1State == EG_SUS) begin
          gState = EG_ATT;
          if (rA >= 6'd62) gAtt = 10'd0;
        end
        if (!sg[1]) gPhase = 20'd0;
      end
      if (s1State == EG_REL) gAtt = 10'h3ff;
    end
  end

  // the envelope: transitions, rate and increment
  reg  [1:0] eStateX;
  reg  [5:0] eRate;
  reg [28:0] eShifted;
  reg  [2:0] eRel;
  reg [31:0] eRow;
  always @* begin
    eStateX = s2State;
    if (envTick && eStateX == EG_ATT && s2Att == 10'd0) eStateX = EG_DEC;
    if (envTick && eStateX == EG_DEC && s2Att >= sus) eStateX = EG_SUS;
    case (eStateX)
      EG_ATT:  eRate = rA;
      EG_DEC:  eRate = rD;
      EG_SUS:  eRate = rS;
      default: eRate = rR;
    endcase
    eShifted = {15'd0, ech} << eRate[5:2];
    eRel     = eRate[5:2] <= 4'd11 ? eShifted[13:11] : ech[2:0];
    eRow     = incRow(eRate);
  end
  wire [3:0]  eInc  = eRow[{eRel, 2'b00} +: 4];
  wire [5:0]  eFall = sg[3] ? {s3Inc, 2'b00} : {2'b00, s3Inc};
  wire [17:0] bd    = {1'b0, base} + {{12{det[5]}}, det};      // (kept to 17 bits)
  wire [19:0] newPhase = s2Phase + step[19:0];
  wire [9:0]  heard = s2Inv ? 10'h200 - s4Att : s4Att;

  // ------------------------------------------------- combinational: output
  reg  [9:0] algRow;  // op2in 0, op3in 3:1, op4in 6:4, outputs O1 7, O2 8, O3 9
  always @* begin
    case (alg)
      3'd0: algRow = {3'b000, 3'd3, 3'd2, 1'd1};
      3'd1: algRow = {3'b000, 3'd3, 3'd5, 1'd0};
      3'd2: algRow = {3'b000, 3'd6, 3'd2, 1'd0};
      3'd3: algRow = {3'b000, 3'd7, 3'd0, 1'd1};
      3'd4: algRow = {3'b010, 3'd3, 3'd0, 1'd1};
      3'd5: algRow = {3'b110, 3'd1, 3'd1, 1'd1};
      3'd6: algRow = {3'b110, 3'd0, 3'd0, 1'd1};
      default: algRow = {3'b111, 3'd0, 3'd0, 1'd0};
    endcase
  end
  function signed [14:0] opSel(input [2:0] k, input signed [13:0] o1, input signed [13:0] o2,
                               input signed [13:0] o3);
    case (k)
      3'd1: opSel = o1;
      3'd2: opSel = o2;
      3'd3: opSel = o3;
      3'd5: opSel = o1 + o2;
      3'd6: opSel = o1 + o3;
      3'd7: opSel = o2 + o3;
      default: opSel = 15'sd0;
    endcase
  endfunction
  reg signed [14:0] modSrc, mod;
  always @* begin
    case (i)
      2'd0: modSrc = fb0 + fb1;
      2'd1: modSrc = opSel({2'b00, algRow[0]}, opo[0], opo[1], opo[2]);
      2'd2: modSrc = opSel(algRow[3:1], opo[0], opo[1], opo[2]);
      default: modSrc = opSel(algRow[6:4], opo[0], opo[1], opo[2]);
    endcase
    if (i == 2'd0) mod = fbk == 3'd0 ? 15'sd0 : modSrc >>> (4'd10 - {1'b0, fbk});
    else mod = modSrc >>> 1;
  end
  wire [9:0]  oPhase = phx[i] + mod[9:0];
  assign      sinAddr = oPhase[8] ? ~oPhase[7:0] : oPhase[7:0];
  wire [10:0] envSum = {1'b0, attx[i]} + {1'b0, tlx[i], 3'b000};
  wire [12:0] xAtt   = {1'b0, sinQ} + {1'b0, envT, 2'b00};
  assign      powAddr = xAtt[7:0];
  wire [12:0] vol    = {1'b1, powQ, 2'b00} >> xsh;
  assign oVal = quiet ? 14'sd0 : sign ? -$signed({1'b0, vol}) : $signed({1'b0, vol});
  wire signed [15:0] chOut = opo[3] + (algRow[7] ? opo[0] : 14'sd0) + (algRow[8] ? opo[1] : 14'sd0)
                                    + (algRow[9] ? opo[2] : 14'sd0);

  // the DAC: the 10.3 floating point and back
  function signed [15:0] roundtrip(input signed [18:0] v);
    reg signed [15:0] s;
    reg [14:0] scan;
    reg [2:0]  drop;
    begin
      s = v < -19'sd32768 ? -16'sd32768 : v > 19'sd32767 ? 16'sd32767 : v[15:0];
      scan = s[14:0] ^ {15{s[15]}};
      drop = scan[14] ? 3'd6 : scan[13] ? 3'd5 : scan[12] ? 3'd4 : scan[11] ? 3'd3 :
             scan[10] ? 3'd2 : scan[9] ? 3'd1 : 3'd0;
      // ymfm returns a clipped value as it is
      roundtrip = v < -19'sd32768 || v > 19'sd32767 ? s : s & ~((16'sd1 <<< drop) - 16'sd1);
    end
  endfunction

  // ------------------------------------------------------------ the engine
  always @(posedge clock) begin
    io_sample <= 1'b0;
    ostWe <= 1'b0;
    if (reset) begin
      st <= S_INIT; initSlot <= 4'd0;
      addr <= 8'd0; pre6 <= 1'b1;
      rFbCon[0] <= 6'd0; rFbCon[1] <= 6'd0; rFbCon[2] <= 6'd0; rFbCon[3] <= 6'd0;
      fLatch <= 6'd0; fLatch3 <= 6'd0;
      liveN <= 16'd0; liveC <= 4'd0; modified <= 1'b1;
      pc <= 7'd0; due <= 1'b0; total <= 4'd0;
      ecl <= 2'd0; ech <= 14'd0; pcnt <= 13'd0; active <= 3'h7;
      io_fm <= 16'sd0; io_overrun <= 1'b0;
      acc <= 19'sd0;
      c <= 2'd0; i <= 2'd0;
    end else begin
      if (io_wr && !io_a0) begin
        addr <= io_din;
        if (io_din == 8'h2d) pre6 <= 1'b1;
        if (io_din == 8'h2e) pre6 <= 1'b0;
      end
      if (push && qCnt == 3'd4 && !apply) io_overrun <= 1'b1;

      if (cen) pc <= pc == 7'd71 ? 7'd0 : pc + 7'd1;

      case (st)
        S_INIT: begin
          ostWe <= 1'b1; ostWa <= initSlot; ostWd <= {2'b00, EG_REL, 10'h3ff, 20'd0};
          initSlot <= initSlot + 4'd1;
          if (initSlot == 4'd15) st <= S_IDLE;
        end

        S_IDLE: if (start) begin
          due <= 1'b0;
          total <= total + 4'd1;
          st <= S_BEGIN;
        end

        // ymfm's fm_engine_base::clock: prepare?, the envelope counter
        S_BEGIN: begin
          prep <= modified || pcnt >= 13'd4096;
          pcnt <= (modified || pcnt >= 13'd4096) ? 13'd0 : pcnt + 13'd1;
          modified <= 1'b0;
          multi <= rMode[7:6] != 2'd0;
          if (ecl == 2'd2) begin ecl <= 2'd0; ech <= ech + 14'd1; envTick <= 1'b1; end
          else begin ecl <= ecl + 2'd1; envTick <= 1'b0; end
          c <= 2'd0; i <= 2'd0;
          st <= S_C0;
        end

        // an operator clocked (fm_operator::prepare, ::clock); its registers
        // and state are read at slot
        S_C0: begin
          // i 0: fb0 <= fb1, fb1 <= fbin (fbRam)
          st <= S_C1;
        end
        S_C1: begin
          rA <= cA; rD <= cD; rS <= cS; rR <= cR;
          sus <= {d1l == 4'hf, d1l, 5'd0};
          det <= cDet;
          mulx <= qDtMul[3:0] == 4'd0 ? 5'd1 : {qDtMul[3:0], 1'b0};
          sg <= qSsgEg;
          base <= 17'(({7'd0, bf[10:0], 1'b0} << blk) >> 2);
          s1Key <= pKey; s1Inv <= pInv; s1State <= pState; s1Att <= pAtt; s1Phase <= pPhase;
          if (prep) begin
            if (c == 2'd2) liveC[i] <= 1'b0;
            actAcc <= (i == 2'd0 ? 1'b0 : actAcc) | pActive;
            if (i == 2'd3) active[c] <= actAcc | pActive;
          end
          tlx[i] <= qTl;
          st <= S_C2;
        end
        S_C2: begin
          s2Inv <= gInv; s2State <= gState; s2Att <= gAtt; s2Phase <= gPhase;
          step <= ({5'd0, bd[16:0]} * {17'd0, mulx}) >> 1;
          st <= S_C3;
        end
        S_C3: begin
          s3State <= eStateX; s3Rate <= eRate; s3Inc <= eInc;
          s3Do <= envTick && eShifted[10:0] == 11'd0;
          st <= S_C4;
        end
        S_C4: begin
          s4Att <= s2Att;
          if (s3Do) begin
            if (s3State == EG_ATT) begin
              if (s3Rate < 6'd62)
                s4Att <= s2Att - (({4'd0, s2Att} + 14'd1) * {10'd0, s3Inc} + 14'd15 >> 4);
            end else if (!sg[3] || !s2Att[9])
              s4Att <= ({1'b0, s2Att} + {5'd0, eFall}) >= 11'd1024 ? 10'h3ff : s2Att + {4'd0, eFall};
          end
          st <= S_C5;
        end
        S_C5: begin
          ostWe <= 1'b1; ostWa <= slot;
          ostWd <= {s1Key, s2Inv, s3State, s4Att, newPhase};
          phx[i] <= newPhase[19:10];
          attx[i] <= heard;
          offx[i] <= s4Att > 10'h380;
          i <= i + 2'd1;
          st <= i == 2'd3 ? S_O0 : S_C0;
        end

        // the channel's operators computed (fm_channel::output_4op)
        S_O0: begin
          sign <= oPhase[9];
          quiet <= offx[i];
          envT <= envSum > 11'h3ff ? 10'h3ff : envSum[9:0];
          st <= S_O1;
        end
        S_O1: begin
          xsh <= xAtt[12:8];
          st <= S_O2;
        end
        S_O2: begin
          opo[i] <= oVal;
          // i 0 and the channel active: fbin <= oVal (fbRam)
          i <= i + 2'd1;
          st <= i == 2'd3 ? S_O3 : S_O0;
        end
        S_O3: begin
          if (active[c]) acc <= acc + {{3{chOut[15]}}, chOut};
          c <= c + 2'd1;
          st <= c == 2'd2 ? S_FIN : S_C0;
        end
        S_FIN: begin
          io_fm <= roundtrip(acc);
          io_sample <= 1'b1;
          acc <= 19'sd0;
          st <= S_IDLE;
        end
        default: st <= S_IDLE;
      endcase

      // a queued write, a timer register's (which marks the channels
      // modified as any other does), CSM's key on
      if (apply || (wrData && timerReg)) modified <= 1'b1;
      if (apply)
        case (wa[7:4])
          4'h2: if (wa[3:0] == 4'h8 && wd[1:0] != 2'd3) begin
            liveN[{2'b00, wd[1:0]}] <= wd[4];
            liveN[{2'b10, wd[1:0]}] <= wd[5];
            liveN[{2'b01, wd[1:0]}] <= wd[6];
            liveN[{2'b11, wd[1:0]}] <= wd[7];
          end
          4'ha: if (wa[2] && wa[1:0] != 2'd3) begin
            if (wa[3]) fLatch3 <= wd[5:0]; else fLatch <= wd[5:0];
          end
          4'hb: if (wa[3:2] == 2'b00) rFbCon[wa[1:0]] <= wd[5:0];
          default: ;
        endcase
      if (st == S_IDLE && csmPend) begin
        liveC <= 4'hf;
        modified <= 1'b1;
      end

      if (fmTick) begin
        if (due) io_overrun <= 1'b1;
        due <= 1'b1;
      end

      if (ssChW && ssK == 3'd0) rFbCon[ssA[4:3]] <= ssD[5:0];
      if (ssChipW)
        case (ssA[4:0])
          5'd0:  addr <= ssD[15:8];
          5'd6:  liveN <= ssD;
          5'd7:  begin liveC <= ssD[15:12]; fLatch <= ssD[11:6]; fLatch3 <= ssD[5:0]; end
          5'd8:  begin ech <= ssD[15:2]; ecl <= ssD[1:0]; end
          5'd9:  begin active <= ssD[15:13]; pcnt <= ssD[12:0]; end
          5'd10: begin pre6 <= ssD[12]; modified <= ssD[11]; total <= ssD[10:7]; pc <= ssD[6:0]; end
          5'd11: io_fm <= ssD;
          default: ;
        endcase
    end
  end

  // -------------------------------------------- a save state's words, read
  // (not on the clock a sample falls due: the freeze comes a clock after,
  // and the engine would begin it while the board stands)
  assign io_ss_quiet = st == S_IDLE && !due && qCnt == 3'd0 && !csmPend && !fmTick &&
                       !ssgTick && !ssgDue && !ssgOut && !ssgTake;
  always @* begin
    io_ss_q = 16'h0000;
    if (io_ss_addr[8:7] == 2'b00)
      case (io_ss_addr[2:0])
        3'd0: io_ss_q = {1'b0, qDtMul, 1'b0, qTl};
        3'd1: io_ss_q = {qKsAr, 3'd0, qD1r};
        3'd2: io_ss_q = {3'd0, qD2r, qD1lRr};
        3'd3: io_ss_q = {2'd0, qOst[33:20]};
        3'd4: io_ss_q = {qSsgEg, 8'd0, qOst[19:16]};
        3'd5: io_ss_q = qOst[15:0];
        default: ;
      endcase
    else if (io_ss_addr[8:5] == 4'b1000)
      case (io_ss_addr[2:0])
        3'd0: io_ss_q = {10'd0, rFbCon[io_ss_addr[4:3]]};
        3'd2: io_ss_q = {2'd0, fbQ[41:28]};
        3'd3: io_ss_q = {2'd0, fbQ[27:14]};
        3'd4: io_ss_q = {2'd0, fbQ[13:0]};
        default: ;
      endcase
    else if (io_ss_addr[8:3] == 6'b100100) io_ss_q = {2'd0, bf};
    else if (io_ss_addr[8:3] == 6'b100110) io_ss_q = {sReg[{io_ss_addr[2:0], 1'b0}], sReg[{io_ss_addr[2:0], 1'b1}]};
    else if (io_ss_addr[8:5] == 4'b1010)
      case (io_ss_addr[4:0])
        5'd0:  io_ss_q = {addr, rTaHi};
        5'd1:  io_ss_q = {rTb, rMode};
        5'd2:  io_ss_q = {rTaLo, runA, runB, flagA, flagB, busyCnt};
        5'd3:  io_ss_q = cntA[15:0];
        5'd4:  io_ss_q = cntB[15:0];
        5'd5:  io_ss_q = {8'd0, cntA[19:16], cntB[19:16]};
        5'd6:  io_ss_q = liveN;
        5'd7:  io_ss_q = {liveC, fLatch, fLatch3};
        5'd8:  io_ss_q = {ech, ecl};
        5'd9:  io_ss_q = {active, pcnt};
        5'd10: io_ss_q = {3'd0, pre6, modified, total, pc};
        5'd11: io_ss_q = io_fm;
        5'd16: io_ss_q = {1'b0, tState, tCnt[0]};
        5'd17: io_ss_q = {4'd0, tCnt[1]};
        5'd18: io_ss_q = {4'd0, tCnt[2]};
        5'd19: io_ss_q = eCnt;
        5'd20: io_ss_q = {2'd0, eState, 1'b0, nCnt};
        5'd21: io_ss_q = nLfsr[15:0];
        5'd22: io_ss_q = {9'd0, nLfsr[16], pcS};
        5'd23: io_ss_q = ssgSum;
        5'd24: io_ss_q = io_ssg;
        default: ;
      endcase
  end
endmodule
