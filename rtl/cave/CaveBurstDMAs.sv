// This file is a Codex-assisted rewrite based on the original work of
// Josh Bassett (nullobject).

module CaveRomCopyDma(
  input         clock,
  input         reset,
  input         io_start,
  output        io_busy,
  output        io_in_rd,
  output [31:0] io_in_addr,
  input  [63:0] io_in_dout,
  input         io_in_wait_n,
  input         io_in_valid,
  input         io_in_burstDone,
  output        io_out_wr,
  output [31:0] io_out_addr,
  output [63:0] io_out_din,
  input         io_out_wait_n
);

  localparam [5:0] FIFO_LOW_WATERMARK = 6'd17;

  wire        fifo_enq_valid;
  wire        fifo_deq_valid;
  wire [5:0]  fifo_count;
  reg         read_enable;
  reg         write_enable;
  reg         read_pending;
  reg  [21:0] word_counter;
  reg  [17:0] burst_counter;

  wire        busy = read_enable | write_enable;
  wire        start = io_start & ~busy;
  wire        read = read_enable & ~read_pending & (fifo_count < FIFO_LOW_WATERMARK);
  wire        write = write_enable & fifo_deq_valid;
  wire        effective_write = write & io_out_wait_n;
  wire        last_word_accepted = effective_write & (&word_counter);
  wire        last_burst_done = io_in_burstDone & (&burst_counter);

  always @(posedge clock) begin
    if (reset) begin
      read_enable <= 1'b0;
      write_enable <= 1'b0;
      read_pending <= 1'b0;
      word_counter <= 22'd0;
      burst_counter <= 18'd0;
    end
    else begin
      read_enable <= start | (read_enable & ~last_burst_done);
      write_enable <= start | (write_enable & ~last_word_accepted);
      read_pending <= ~io_in_burstDone & ((read & io_in_wait_n) | read_pending);
      if (effective_write)
        word_counter <= word_counter + 22'd1;
      if (io_in_burstDone)
        burst_counter <= burst_counter + 18'd1;
    end
  end // always @(posedge)

  assign fifo_enq_valid = io_in_valid & read_pending;

  CaveSyncQueue #(
    .ADDR_WIDTH (5),
    .DATA_WIDTH (64),
    .DEPTH      (32)
  ) fifo (
    .clock        (clock),
    .reset        (reset),
    .io_enq_ready (),
    .io_enq_valid (fifo_enq_valid),
    .io_enq_bits  (io_in_dout),
    .io_deq_ready (effective_write),
    .io_deq_valid (fifo_deq_valid),
    .io_deq_bits  (io_out_din),
    .io_count     (fifo_count),
    .io_flush     (start)
  );

  assign io_busy = busy;
  assign io_in_rd = read;
  assign io_in_addr = {7'h0, burst_counter, 7'h0};
  assign io_out_wr = write;
  assign io_out_addr = {7'h0, word_counter, 3'h0};
endmodule

module CaveFramebufferLineReadDma(
  input         clock,
  input         reset,
  input         io_start,
  output        io_busy,
  output        io_in_rd,
  output [31:0] io_in_addr,
  input  [63:0] io_in_dout,
  input         io_in_wait_n,
  input         io_in_valid,
  input         io_in_burstDone,
  output        io_out_wr,
  output [31:0] io_out_addr,
  output [63:0] io_out_din
);

  localparam [5:0] FIFO_LOW_WATERMARK = 6'd17;

  wire       fifo_enq_valid;
  wire       fifo_deq_valid;
  wire [5:0] fifo_count;
  reg        read_enable;
  reg        write_enable;
  reg        read_pending;
  reg  [6:0] word_counter;
  reg  [2:0] burst_counter;

  wire       start = io_start & ~(read_enable | write_enable);
  wire       read = read_enable & ~read_pending & (fifo_count < FIFO_LOW_WATERMARK);
  wire       write = write_enable & fifo_deq_valid;
  wire       last_word_written = write & (&word_counter);
  wire       last_burst_done = io_in_burstDone & (&burst_counter);

  always @(posedge clock) begin
    if (reset) begin
      read_enable <= 1'b0;
      write_enable <= 1'b0;
      read_pending <= 1'b0;
      word_counter <= 7'd0;
      burst_counter <= 3'd0;
    end
    else begin
      read_enable <= start | (read_enable & ~last_burst_done);
      write_enable <= start | (write_enable & ~last_word_written);
      read_pending <= ~io_in_burstDone & ((read & io_in_wait_n) | read_pending);
      if (write)
        word_counter <= word_counter + 7'd1;
      if (io_in_burstDone)
        burst_counter <= burst_counter + 3'd1;
    end
  end // always @(posedge)

  assign fifo_enq_valid = io_in_valid & read_pending;

  CaveSyncQueue #(
    .ADDR_WIDTH (5),
    .DATA_WIDTH (64),
    .DEPTH      (32)
  ) fifo (
    .clock        (clock),
    .reset        (reset),
    .io_enq_ready (),
    .io_enq_valid (fifo_enq_valid),
    .io_enq_bits  (io_in_dout),
    .io_deq_ready (write),
    .io_deq_valid (fifo_deq_valid),
    .io_deq_bits  (io_out_din),
    .io_count     (fifo_count),
    .io_flush     (start)
  );

  assign io_in_rd = read;
  assign io_in_addr = {22'h0, burst_counter, 7'h0};
  assign io_out_wr = write;
  assign io_out_addr = {22'h0, word_counter, 3'h0};
  assign io_busy = read_enable | write_enable | read_pending | (|fifo_count);
endmodule

module CaveFramebufferClearDma(
  input         clock,
  input         reset,
  input         io_start,
  input  [7:0]  io_wordsPerLine,
  input  [8:0]  io_lines,
  output        io_busy,
  output        io_out_wr,
  output [31:0] io_out_addr,
  output [63:0] io_out_din,
  output [7:0]  io_out_burstLength,
  input         io_out_wait_n,
  input         io_out_burstDone
);

  localparam [7:0] MAX_BURST_LENGTH = 8'd64;

  reg        busyReg;
  reg [8:0]  lineReg;
  reg [7:0]  wordReg;
  reg [7:0]  wordsPerLineReg;
  reg [8:0]  linesReg;

  wire       start = io_start & ~busyReg & (|io_wordsPerLine) & (|io_lines);
  wire       burstDone = busyReg & io_out_burstDone;
  // The burst's length, min(words left in the line, 64), is a function of
  // wordReg and wordsPerLineReg alone, so it is kept in a register written
  // with them (always equal to it): the frame buffer ends a burst on it, and
  // working it out from wordReg on the same clock put the subtract and the
  // compare in a loop back through the frame buffer's beat count.
  reg  [7:0] burstLength;
  function [7:0] lengthFrom(input [7:0] words, input [7:0] word);
    reg [8:0] left;
    begin
      left = {1'b0, words} - {1'b0, word};
      lengthFrom = (left > {1'b0, MAX_BURST_LENGTH}) ? MAX_BURST_LENGTH : left[7:0];
    end
  endfunction
  wire [8:0] nextWord = {1'b0, wordReg} + {1'b0, burstLength};
  wire       lineDone = nextWord >= {1'b0, wordsPerLineReg};
  wire       lastLine = lineReg == (linesReg - 9'd1);

  always @(posedge clock) begin
    if (reset) begin
      busyReg <= 1'b0;
      lineReg <= 9'd0;
      wordReg <= 8'd0;
      wordsPerLineReg <= 8'd0;
      linesReg <= 9'd0;
      burstLength <= 8'd0;
    end
    else begin
      if (start) begin
        busyReg <= 1'b1;
        lineReg <= 9'd0;
        wordReg <= 8'd0;
        wordsPerLineReg <= io_wordsPerLine;
        linesReg <= io_lines;
        burstLength <= lengthFrom(io_wordsPerLine, 8'd0);
      end
      else if (burstDone) begin
        if (lineDone & lastLine) begin
          busyReg <= 1'b0;
          lineReg <= 9'd0;
          wordReg <= 8'd0;
          burstLength <= lengthFrom(wordsPerLineReg, 8'd0);
        end
        else if (lineDone) begin
          lineReg <= lineReg + 9'd1;
          wordReg <= 8'd0;
          burstLength <= lengthFrom(wordsPerLineReg, 8'd0);
        end
        else begin
          wordReg <= nextWord[7:0];
          burstLength <= lengthFrom(wordsPerLineReg, nextWord[7:0]);
        end
      end
    end
  end

  assign io_out_wr = busyReg;
  assign io_out_addr = {13'h0, lineReg, 10'h0} + {21'h0, wordReg, 3'h0};
  assign io_out_din = 64'h0;
  assign io_out_burstLength = burstLength;
  assign io_busy = busyReg;
endmodule
