// This file is a Codex-assisted rewrite based on the original work of
// Josh Bassett (nullobject).
//
// Cave 68000 for Analogue Pocket: the line DMA's reads leave on a port of
// their own (io_ddrRd_*, 16-beat bursts) instead of sharing the arbiter with
// the clear DMA and the request queue. On DDR the shared port cost nothing;
// on the Pocket the two pages are two PSRAM chips, and a clear burst in
// progress on the page being drawn held the next line's read off the page
// on screen long enough for the beam to overtake it (sprite pixels of the
// line before, in 8-pixel pieces). io_ddr_* now only writes.

module SpriteFrameBuffer(
  input         clock,
  input         reset,
  input         io_videoClock,
  input         io_enable,
  input         io_ss_hold,
  input         io_ss_canonicalize,
  input         io_swap,
  input  [8:0]  io_video_pos_y,
  input  [8:0]  io_video_regs_size_x,
  input  [8:0]  io_video_regs_size_y,
  input         io_video_hBlank,
  input  [8:0]  io_lineBuffer_addr,
  output [15:0] io_lineBuffer_dout,
  input         io_frameBuffer_wr,
  input  [16:0] io_frameBuffer_addr,
  input  [15:0] io_frameBuffer_din,
  output        io_frameBuffer_wait_n,
  output        io_ddrRd_rd,
  output [31:0] io_ddrRd_addr,
  input  [63:0] io_ddrRd_dout,
  input         io_ddrRd_wait_n,
  input         io_ddrRd_valid,
  input         io_ddrRd_burstDone,
  output        io_ddr_wr,
  output [31:0] io_ddr_addr,
  output [7:0]  io_ddr_mask,
  output [63:0] io_ddr_din,
  input         io_ddr_wait_n,
  output [7:0]  io_ddr_burstLength,
  input         io_ddr_burstDone,
  output        io_ss_idle,
  // no clear and no write of the blitter's waiting or going out (a save
  // state's freeze waits for it; the line reads aren't counted)
  output        io_writes_idle,
  // the page being drawn (the other is on screen): a save state's
  output        io_writePage
);
  wire        lineBuffer_wr;
  wire [6:0]  lineBuffer_addr;
  wire [63:0] lineBuffer_din;

  wire        lineBufferDma_start;
  wire        lineBufferDma_in_rd;
  wire [31:0] lineBufferDma_in_addr;
  wire [63:0] lineBufferDma_in_dout;
  wire        lineBufferDma_in_wait_n;
  wire        lineBufferDma_in_valid;
  wire        lineBufferDma_in_burstDone;
  wire [31:0] lineBufferDma_out_addr;
  wire        lineBufferDma_busy;

  wire        frameBufferDma_start;
  wire        frameBufferDma_out_wr;
  wire [31:0] frameBufferDma_out_addr;
  wire [63:0] frameBufferDma_out_din;
  wire [7:0]  frameBufferDma_out_burstLength;
  wire        frameBufferDma_out_wait_n;
  wire        frameBufferDma_out_burstDone;
  wire        frameBufferDma_busy;

  wire        queue_out_wr;
  wire [31:0] queue_out_addr;
  wire [7:0]  queue_out_mask;
  wire [63:0] queue_out_din;
  wire        queue_out_wait_n;
  wire        queue_idle;
  wire        ddrArbiter_idle;

  wire [31:0] page_addrRead;
  wire [31:0] page_addrWrite;
  wire [31:0] ddr_lineBuffer_addr;
  wire [31:0] ddr_frameBufferClear_addr;
  wire [31:0] ddr_frameBufferQueue_addr;
  wire [9:0]  clearWidthPlus3 = {1'b0, io_video_regs_size_x} + 10'd3;
  wire [7:0]  clearWordsPerLine = clearWidthPlus3[9:2];
  wire [8:0]  clearLines = io_video_regs_size_y;

  reg hBlank_r;
  reg hBlank;
  reg hBlankPrev;
  reg enableReg;

  wire localReset = reset | io_ss_canonicalize;

  always @(posedge clock) begin
    if (reset)
      enableReg <= 1'b0;
    else
      enableReg <= io_enable;
  end

  assign frameBufferDma_start = enableReg & ~io_ss_hold & io_swap;

  always @(posedge clock) begin
    if (localReset) begin
      hBlank_r <= 1'b0;
      hBlank <= 1'b0;
      hBlankPrev <= 1'b0;
    end
    else begin
      hBlank_r <= io_video_hBlank;
      hBlank <= hBlank_r;
      hBlankPrev <= hBlank;
    end
  end

  assign lineBufferDma_start =
    enableReg & ~io_ss_hold & hBlank & ~hBlankPrev;
  assign lineBuffer_addr = lineBufferDma_out_addr[9:3];

  CaveTrueDualPortRam #(
    .ADDR_WIDTH_A (7),
    .ADDR_WIDTH_B (9),
    .DATA_WIDTH_A (64),
    .DATA_WIDTH_B (16),
    .DEPTH_A      (128),
    .DEPTH_B      (512),
    .MASK_ENABLE  (0)
  ) lineBuffer (
    .clock_a (clock),
    .rd_a    (1'b0),
    .wr_a    (lineBuffer_wr),
    .addr_a  (lineBuffer_addr),
    .mask_a  (8'hFF),
    .din_a   (lineBuffer_din),
    .dout_a  (),
    .clock_b (io_videoClock),
    .rd_b    (1'b1),
    .addr_b  (io_lineBuffer_addr),
    .dout_b  (io_lineBuffer_dout)
  );

  CavePageFlipper #(
    .BASE_PAGE             (11'h121),
    .SUPPORT_TRIPLE_BUFFER (1'b0)
  ) pageFlipper (
    .clock        (clock),
    .reset        (localReset),
    .io_mode      (1'b0),
    .io_swapRead  (1'b0),
    .io_swapWrite (frameBufferDma_start),
    .io_addrRead  (page_addrRead),
    .io_addrWrite (page_addrWrite)
  );

  CaveFramebufferLineReadDma lineBufferDma (
    .clock           (clock),
    .reset           (localReset),
    .io_start        (lineBufferDma_start),
    .io_busy         (lineBufferDma_busy),
    .io_in_rd        (lineBufferDma_in_rd),
    .io_in_addr      (lineBufferDma_in_addr),
    .io_in_dout      (lineBufferDma_in_dout),
    .io_in_wait_n    (lineBufferDma_in_wait_n),
    .io_in_valid     (lineBufferDma_in_valid),
    .io_in_burstDone (lineBufferDma_in_burstDone),
    .io_out_wr       (lineBuffer_wr),
    .io_out_addr     (lineBufferDma_out_addr),
    .io_out_din      (lineBuffer_din)
  );

  CaveSpriteFramebufferRequestQueue queue (
    .clock         (clock),
    .reset         (localReset),
    .io_enable     (enableReg),
    .io_readClock  (clock),
    .io_in_wr      (io_frameBuffer_wr),
    .io_in_addr    (io_frameBuffer_addr),
    .io_in_din     (io_frameBuffer_din),
    .io_in_wait_n  (io_frameBuffer_wait_n),
    .io_idle       (queue_idle),
    .io_out_wr     (queue_out_wr),
    .io_out_addr   (queue_out_addr),
    .io_out_mask   (queue_out_mask),
    .io_out_din    (queue_out_din),
    .io_out_wait_n (queue_out_wait_n)
  );

  CaveFramebufferClearDma frameBufferDma (
    .clock            (clock),
    .reset            (localReset),
    .io_start         (frameBufferDma_start),
    .io_wordsPerLine  (clearWordsPerLine),
    .io_lines         (clearLines),
    .io_busy          (frameBufferDma_busy),
    .io_out_wr        (frameBufferDma_out_wr),
    .io_out_addr      (frameBufferDma_out_addr),
    .io_out_din       (frameBufferDma_out_din),
    .io_out_burstLength (frameBufferDma_out_burstLength),
    .io_out_wait_n    (frameBufferDma_out_wait_n),
    .io_out_burstDone (frameBufferDma_out_burstDone)
  );

  assign ddr_lineBuffer_addr =
    32'(lineBufferDma_in_addr
        + 32'(page_addrRead + {13'h0, 9'(io_video_pos_y + 9'h1), 10'h0}));
  assign ddr_frameBufferClear_addr = 32'(frameBufferDma_out_addr + page_addrWrite);
  assign ddr_frameBufferQueue_addr = 32'(queue_out_addr + page_addrWrite);

  CaveSpriteFramebufferDdrArbiter ddrArbiter (
    .clock              (clock),
    .reset              (localReset),
    .io_in_0_rd         (1'b0),
    .io_in_0_addr       (32'h0),
    .io_in_0_dout       (),
    .io_in_0_wait_n     (),
    .io_in_0_valid      (),
    .io_in_0_burstDone  (),
    .io_in_1_wr         (frameBufferDma_out_wr),
    .io_in_1_addr       (ddr_frameBufferClear_addr),
    .io_in_1_din        (frameBufferDma_out_din),
    .io_in_1_burstLength (frameBufferDma_out_burstLength),
    .io_in_1_wait_n     (frameBufferDma_out_wait_n),
    .io_in_1_burstDone  (frameBufferDma_out_burstDone),
    .io_in_2_wr         (queue_out_wr),
    .io_in_2_addr       (ddr_frameBufferQueue_addr),
    .io_in_2_mask       (queue_out_mask),
    .io_in_2_din        (queue_out_din),
    .io_in_2_wait_n     (queue_out_wait_n),
    .io_out_rd          (),
    .io_out_wr          (io_ddr_wr),
    .io_out_addr        (io_ddr_addr),
    .io_out_mask        (io_ddr_mask),
    .io_out_din         (io_ddr_din),
    .io_out_dout        (64'h0),
    .io_out_wait_n      (io_ddr_wait_n),
    .io_out_valid       (1'b0),
    .io_out_burstLength (io_ddr_burstLength),
    .io_out_burstDone   (io_ddr_burstDone),
    .io_idle            (ddrArbiter_idle)
  );

  assign io_ddrRd_rd                = lineBufferDma_in_rd;
  assign io_ddrRd_addr              = ddr_lineBuffer_addr;
  assign lineBufferDma_in_dout      = io_ddrRd_dout;
  assign lineBufferDma_in_wait_n    = io_ddrRd_wait_n;
  assign lineBufferDma_in_valid     = io_ddrRd_valid;
  assign lineBufferDma_in_burstDone = io_ddrRd_burstDone;

  assign io_writePage = page_addrWrite[19];
  assign io_writes_idle = ~frameBufferDma_busy & queue_idle & ddrArbiter_idle;
  assign io_ss_idle =
    ~lineBufferDma_busy &
    ~frameBufferDma_busy &
    queue_idle &
    ddrArbiter_idle;
endmodule
