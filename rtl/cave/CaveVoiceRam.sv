// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket: a sound chip's per-voice registers, a record
// a voice, in an MLAB instead of flip-flops.
//
// One address for reading and writing; the read is combinational, so the
// record at the address can be changed in part and written back on the same
// clock (the caller merges). A voice not written since reset reads as INIT,
// as the flip-flops' reset left it: eight flags, cleared by reset and set by
// a write, stand in for clearing the RAM.
module CaveVoiceRam #(
  parameter integer WIDTH = 8,
  parameter integer ADDR_WIDTH = 3,
  parameter [WIDTH-1:0] INIT = {WIDTH{1'b0}}
) (
  input                    clock,
  input                    reset,
  input  [ADDR_WIDTH-1:0]  addr,
  input                    we,
  input  [WIDTH-1:0]       wd,
  output [WIDTH-1:0]       rd
);
  localparam integer DEPTH = 1 << ADDR_WIDTH;

  (* ramstyle = "MLAB, no_rw_check" *) reg [WIDTH-1:0] memory [0:DEPTH-1];
  reg [DEPTH-1:0] written;

  always @(posedge clock) begin
    if (we && !reset)
      memory[addr] <= wd;
  end

  always @(posedge clock) begin
    if (reset)
      written <= {DEPTH{1'b0}};
    else if (we)
      written[addr] <= 1'b1;
  end

  assign rd = written[addr] ? memory[addr] : INIT;
endmodule
