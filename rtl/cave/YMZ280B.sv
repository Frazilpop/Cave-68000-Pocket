// This file is a Codex-assisted rewrite based on the original work of
// Josh Bassett (nullobject).
//
// Cave 68000 for Analogue Pocket: the register side redone to take writes as
// MAME's ymz280b.cpp does (write_to_register), since the channels now play
// as MAME's do (ChannelController): a key on starts a voice only on the
// rising edge of its key bit with key-on enabled, a key off or the enable
// cleared stops it, setting the enable again restarts the looping voices
// still keyed on, and a mode of 0 reads as key off; and to tell a voice's end
// when MAME does: its timer runs out just after the access that brought the
// stream up to date, or at the sound manager's 20 ms update, and a key on or
// off of the voice before then (or the enable cleared) cancels it. A write
// that comes while the voices are being played (or on the clock they are
// begun) waits for them, in a queue: sample n is begun at (n + 1) / rate,
// so MAME, which brings the stream up to floor(t * rate) first, has such a
// write land on sample n + 1, like one made between samples; the ends are
// told after the queue is through. Upstream's save-state ports are gone; a
// save state reaches the chip through io_ss_* below.
//
// Save states (rtl/top/cave68000_state.sv): the chip stops between samples,
// io_ss_quiet – the voices not being played, the queue empty, no sample due
// and no end waiting to be told. There every voice's registers and the
// channel controller's own are in the arrays, and while io_ss_own the
// engine reads and writes them a 16-bit word at a time at io_ss_addr (the
// file's sound words): a voice v at 0x20 v (0-9 these registers, 0x10-0x18
// the controller's), the chip at 0x100 (these) and 0x110 (the controller's).
// A word written so has none of a register write's effects.
//
// The voices' byte registers are a record a voice in an MLAB (CaveVoiceRam),
// at one address: the engine's voice while it owns the chip, the channel
// controller's while it plays the voices, else the voice being written.

// Yamaha YMZ280B: the 68000's side, the voice registers and the status.
module YMZ280B #(
  parameter integer CLOCK_HZ = 32000000,  // the clock, a multiple of 100 Hz
  parameter integer RATE16_INC = 2500,    // ChannelController's
  parameter integer RATE16_DEN = CLOCK_HZ / 100 * 3
) (
  input         clock,
  input         reset,
  input         io_clock16m,          // the chip on 16 MHz (gaia, theroes), not 16.9344
  input         io_pause,             // the board paused: no sample begun
  input         io_cpu_rd,
  input         io_cpu_wr,
  input         io_cpu_addr,
  input  [7:0]  io_cpu_din,
  output [7:0]  io_cpu_dout,
  output        io_rom_rd,
  output [23:0] io_rom_addr,
  input  [7:0]  io_rom_dout,
  input         io_rom_wait_n,
  input         io_rom_valid,
  input  [11:0] io_gain,              // the speaker's gain, 1024 = 1.0
  output        io_audio_valid,
  output [15:0] io_audio,
  output        io_irq,
  output        io_overrun,           // a sample was not done when the next was due
  output        io_ss_quiet,
  input         io_ss_own,
  input  [8:0]  io_ss_addr,
  input         io_ss_we,
  input  [15:0] io_ss_d,
  output [15:0] io_ss_q
);
  reg [7:0]  addrReg;
  reg [7:0]  dataReg;
  reg [7:0]  statusReg;
  reg [7:0]  irqMaskReg;
  reg        irqEnableReg;
  reg        keyOnEnableReg;

  // the voices, as MAME keeps them: the bits read for all eight at once in
  // flip-flops, the rest a record a voice (vr*, at vrAddr)
  reg        looping   [0:7];
  reg        keyOn     [0:7];
  reg [7:0]  playing;
  reg [7:0]  restart;               // keyed on, the channel not yet told
  reg [7:0]  ended;                 // at their end, not yet told
  reg        tellPending;           // an access or the 20 ms update, the ends not yet told

  // the data writes, in order, applied while the voices are not being played
  reg [15:0] queue [0:7];
  reg [2:0]  queueWr, queueRd;
  reg [3:0]  queueCount;
  wire       channelBusy;
  wire       writeAddr  = io_cpu_wr & ~io_cpu_addr;
  wire       writeData  = io_cpu_wr & io_cpu_addr;
  wire       readStatus = io_cpu_rd & io_cpu_addr;
  wire       access     = writeData | readStatus;
  wire       update20;

  wire        apply  = !channelBusy && queueCount != 4'd0;
  wire [7:0]  wReg   = queue[queueRd][15:8];
  wire [7:0]  wData  = queue[queueRd][7:0];
  wire        tell   = tellPending && !channelBusy && queueCount == 4'd0;

  wire [2:0] v = wReg[4:2];
  wire [7:0] keyData = (wData[6:5] == 2'd0) ? {1'b0, wData[6:0]} : wData;

  wire       channelEnded;
  wire [2:0] endedIndex;
  wire       restartTaken;
  wire [2:0] restartIndex;

  // ---- save states: the engine's word port
  wire [2:0]  ssV    = io_ss_addr[7:5];
  wire        ssVoice = !io_ss_addr[8] && io_ss_addr[4:0] < 5'd10;
  wire        ssChip  = io_ss_addr[8] && io_ss_addr[7:4] == 4'd0;
  wire        ssWv    = io_ss_we && ssVoice;
  wire        ssWc    = io_ss_we && ssChip;

  // ---- the voices' record: {fnum, level, pan, start, loop start, loop end, stop}
  wire [2:0]   ch;
  wire [116:0] vrQ;
  wire [8:0]   vrFnum  = vrQ[116:108];
  wire [7:0]   vrLevel = vrQ[107:100];
  wire [3:0]   vrPan   = vrQ[99:96];
  wire [23:0]  vrStart = vrQ[95:72];
  wire [23:0]  vrLoopS = vrQ[71:48];
  wire [23:0]  vrLoopE = vrQ[47:24];
  wire [23:0]  vrStop  = vrQ[23:0];
  wire [2:0]   vrAddr  = io_ss_own ? ssV : channelBusy ? ch : v;
  wire         vrWe    = io_ss_own ? ssWv : (apply && !wReg[7]);
  reg  [8:0]   wFnum;
  reg  [7:0]   wLevel;
  reg  [3:0]   wPan;
  reg  [23:0]  wStart, wLoopS, wLoopE, wStop;
  always @(*) begin
    {wFnum, wLevel, wPan, wStart, wLoopS, wLoopE, wStop} = vrQ;
    if (io_ss_own)
      case (io_ss_addr[3:0])
        4'd0: wFnum = io_ss_d[8:0];
        4'd1: begin wLevel = io_ss_d[15:8]; wPan = io_ss_d[3:0]; end
        4'd2: wStart[23:16] = io_ss_d[7:0];
        4'd3: wStart[15:0]  = io_ss_d;
        4'd4: wLoopS[23:16] = io_ss_d[7:0];
        4'd5: wLoopS[15:0]  = io_ss_d;
        4'd6: wLoopE[23:16] = io_ss_d[7:0];
        4'd7: wLoopE[15:0]  = io_ss_d;
        4'd8: wStop[23:16]  = io_ss_d[7:0];
        4'd9: wStop[15:0]   = io_ss_d;
        default: ;
      endcase
    else
      case ({wReg[6:5], wReg[1:0]})
        4'b00_00: wFnum[7:0] = wData;
        4'b00_01: wFnum[8] = wData[0];
        4'b00_10: wLevel = wData;
        4'b00_11: wPan = wData[3:0];
        4'b01_00: wStart[23:16] = wData;
        4'b01_01: wLoopS[23:16] = wData;
        4'b01_10: wLoopE[23:16] = wData;
        4'b01_11: wStop[23:16]  = wData;
        4'b10_00: wStart[15:8]  = wData;
        4'b10_01: wLoopS[15:8]  = wData;
        4'b10_10: wLoopE[15:8]  = wData;
        4'b10_11: wStop[15:8]   = wData;
        4'b11_00: wStart[7:0]   = wData;
        4'b11_01: wLoopS[7:0]   = wData;
        4'b11_10: wLoopE[7:0]   = wData;
        4'b11_11: wStop[7:0]    = wData;
      endcase
  end
  CaveVoiceRam #(.WIDTH (117)) voiceRam (
    .clock (clock),
    .reset (reset),
    .addr  (vrAddr),
    .we    (vrWe),
    .wd    ({wFnum, wLevel, wPan, wStart, wLoopS, wLoopE, wStop}),
    .rd    (vrQ)
  );
  reg  [15:0] ssQ;
  wire [15:0] ccSsQ;
  wire        ccQuiet;
  always @(*) begin
    ssQ = 16'h0000;
    if (ssVoice)
      case (io_ss_addr[3:0])
        4'd0: ssQ = {ended[ssV], playing[ssV], restart[ssV], looping[ssV], keyOn[ssV], 2'd0, vrFnum};
        4'd1: ssQ = {vrLevel, 4'd0, vrPan};
        4'd2: ssQ = {8'd0, vrStart[23:16]};
        4'd3: ssQ = vrStart[15:0];
        4'd4: ssQ = {8'd0, vrLoopS[23:16]};
        4'd5: ssQ = vrLoopS[15:0];
        4'd6: ssQ = {8'd0, vrLoopE[23:16]};
        4'd7: ssQ = vrLoopE[15:0];
        4'd8: ssQ = {8'd0, vrStop[23:16]};
        4'd9: ssQ = vrStop[15:0];
        default: ;
      endcase
    else if (ssChip)
      case (io_ss_addr[3:0])
        4'd0: ssQ = {addrReg, dataReg};
        4'd1: ssQ = {statusReg, irqMaskReg};
        4'd2: ssQ = {irqEnableReg, keyOnEnableReg, tellPending, 7'd0, queueWr, queueRd};
        default: ;
      endcase
    else
      ssQ = ccSsQ;
  end
  assign io_ss_q = ssQ;
  assign io_ss_quiet = ccQuiet && queueCount == 4'd0 && !tellPending;

  integer i;
  always @(posedge clock) begin
    if (reset) begin
      addrReg <= 8'h00;
      dataReg <= 8'h00;
      statusReg <= 8'h00;
      irqMaskReg <= 8'h00;
      irqEnableReg <= 1'b0;
      keyOnEnableReg <= 1'b0;
      playing <= 8'h00;
      restart <= 8'h00;
      ended <= 8'h00;
      tellPending <= 1'b0;
      queueWr <= 3'd0;
      queueRd <= 3'd0;
      queueCount <= 4'd0;
      for (i = 0; i < 8; i = i + 1) begin
        looping[i] <= 1'b0;   keyOn[i] <= 1'b0;
      end
    end else if (io_ss_own) begin
      if (ssWv && io_ss_addr[3:0] == 4'd0)
        {ended[ssV], playing[ssV], restart[ssV], looping[ssV], keyOn[ssV]} <= io_ss_d[15:11];
      if (ssWc)
        case (io_ss_addr[3:0])
          4'd0: {addrReg, dataReg} <= io_ss_d;
          4'd1: {statusReg, irqMaskReg} <= io_ss_d;
          4'd2: begin
            {irqEnableReg, keyOnEnableReg, tellPending} <= io_ss_d[15:13];
            queueWr <= io_ss_d[5:3];
            queueRd <= io_ss_d[2:0];
            queueCount <= 4'd0;
          end
          default: ;
        endcase
    end else begin
      // the channels: a voice taken back to its start, a voice at its end
      // (which stops it unless it was keyed on again since)
      if (restartTaken)
        restart[restartIndex] <= 1'b0;
      if (channelEnded && !restart[endedIndex])
        playing[endedIndex] <= 1'b0;

      // the ends found so far told after an access (and its write) or the
      // 20 ms update
      tellPending <= access || update20 || (tellPending && !tell);
      ended <= (tell ? 8'h00 : ended) |
               (channelEnded ? (8'h01 << endedIndex) : 8'h00);

      if (writeAddr)
        addrReg <= io_cpu_din;

      if (readStatus)
        dataReg <= statusReg;
      statusReg <= (readStatus ? 8'h00 : statusReg) | (tell ? ended : 8'h00);

      if (writeData) begin
        queue[queueWr] <= {addrReg, io_cpu_din};
        queueWr <= queueWr + 3'd1;
      end
      if (apply)
        queueRd <= queueRd + 3'd1;
      queueCount <= queueCount + {3'd0, writeData} - {3'd0, apply};

      if (apply) begin
        if (~wReg[7]) begin
          // the record's bytes go in through vrWe
          case ({wReg[6:5], wReg[1:0]})
            4'b00_01: begin
              looping[v] <= wData[4];
              keyOn[v] <= keyData[7];
              if (!keyOn[v] && keyData[7] && keyOnEnableReg) begin
                playing[v] <= 1'b1;
                restart[v] <= 1'b1;
                ended[v] <= 1'b0;
              end else if (keyOn[v] && !keyData[7]) begin
                playing[v] <= 1'b0;
                ended[v] <= 1'b0;
              end
            end
            default: ;
          endcase
        end else if (wReg == 8'hFE)
          irqMaskReg <= wData;
        else if (wReg == 8'hFF) begin
          irqEnableReg <= wData[4];
          keyOnEnableReg <= wData[7];
          if (keyOnEnableReg && !wData[7]) begin
            playing <= 8'h00;
            ended <= 8'h00;
          end
          else if (!keyOnEnableReg && wData[7])
            for (i = 0; i < 8; i = i + 1)
              if (keyOn[i] && looping[i])
                playing[i] <= 1'b1;
        end
      end
    end
  end

  // what the channel controller reads of the voice it is on (the record at
  // ch while it is busy)
  ChannelController #(
    .CLOCK_HZ (CLOCK_HZ), .RATE16_INC (RATE16_INC), .RATE16_DEN (RATE16_DEN)
  ) channelCtrl (
    .clock          (clock),
    .reset          (reset),
    .io_clock16m    (io_clock16m),
    .io_access      (access),
    .io_update      (update20),
    .io_hold        (queueCount != 4'd0),
    .io_pause       (io_pause),
    .io_busy        (channelBusy),
    .io_index       (ch),
    .io_fnum        (vrFnum),
    .io_level       (vrLevel),
    .io_pan         (vrPan),
    .io_looping     (looping[ch]),
    .io_keyOn       (keyOn[ch]),
    .io_playing     (playing[ch]),
    .io_restart     (restart[ch]),
    .io_startAddr   (vrStart),
    .io_loopStart   (vrLoopS),
    .io_loopEnd     (vrLoopE),
    .io_stopAddr    (vrStop),
    .io_restartTaken(restartTaken),
    .io_restartIndex(restartIndex),
    .io_ended       (channelEnded),
    .io_endedIndex  (endedIndex),
    .io_gain        (io_gain),
    .io_audio_valid (io_audio_valid),
    .io_audio       (io_audio),
    .io_overrun     (io_overrun),
    .io_rom_rd      (io_rom_rd),
    .io_rom_addr    (io_rom_addr),
    .io_rom_dout    (io_rom_dout),
    .io_rom_wait_n  (io_rom_wait_n),
    .io_rom_valid   (io_rom_valid),
    .io_ss_quiet    (ccQuiet),
    .io_ss_own      (io_ss_own),
    .io_ss_addr     (io_ss_addr),
    .io_ss_we       (io_ss_we),
    .io_ss_d        (io_ss_d),
    .io_ss_q        (ccSsQ)
  );

  assign io_cpu_dout = dataReg;
  assign io_irq = irqEnableReg & (|(statusReg & irqMaskReg));
endmodule
