// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 (Pocket) — the ROM loader as core_top.v has it, for tb_loader.cpp:
// pocket_rom_loader with agg23's data_loader, cave_sdram (kaneko_sdram with
// the banks interleaved) and sdram_model. Read port 0, shared as core_top
// shares port NP: the loader's while it reads Sailor Moon's sprites back, the
// bench's to read the whole SDRAM back once a file is in.

`timescale 1ns/1ps
`default_nettype none

module tb_loader #(
    parameter int unsigned AW = 25,
    parameter bit          UNPACK = 1'b1,
    parameter bit          TILES = 1'b0
) (
    input  wire         clk_74a,
    input  wire         clk,            // 96 MHz
    input  wire         rst,
    input  wire         bridge_wr,
    input  wire [31:0]  bridge_addr,
    input  wire [31:0]  bridge_wr_data,
    input  wire         allcomplete,
    output wire         mem_ready,
    output wire         wr_req,
    output wire [AW:1]  wr_addr,
    output wire [15:0]  wr_din,
    output wire         dl_wr,
    output wire [AW:1]  dl_addr,
    output wire [15:0]  dl_data,
    output wire         rom_loaded,
    output wire         overflow,
    output wire         ldr_rd_req,
    input  wire         rd_req,
    input  wire [AW:1]  rd_addr,
    output wire         rd_ack,
    output wire [63:0]  rd_dout,
    output int unsigned violations
);

wire        wr_ack;
wire [1:0]  wr_be;
wire [AW:1] ldr_rd_addr;

pocket_rom_loader #(.SDR_AW(AW)
`ifndef OLD_LOADER
    , .UNPACK(UNPACK), .TILES(TILES)
`endif
) u_loader (
    .clk_74a(clk_74a), .bridge_wr(bridge_wr), .bridge_endian_little(1'b0),
    .bridge_addr(bridge_addr), .bridge_wr_data(bridge_wr_data),
    .clk(clk), .rst(rst), .mem_ready(mem_ready), .allcomplete_s(allcomplete),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_din(wr_din), .wr_be(wr_be), .wr_ack(wr_ack),
`ifndef OLD_LOADER
    .rd_req(ldr_rd_req), .rd_addr(ldr_rd_addr), .rd_ack(rd_ack), .rd_dout(rd_dout),
`endif
    .dl_wr(dl_wr), .dl_addr(dl_addr), .dl_data(dl_data),
    .rom_loaded(rom_loaded), .overflow(overflow)
);
`ifdef OLD_LOADER
assign ldr_rd_req = 1'b0;
assign ldr_rd_addr = '0;
`endif

wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
wire [1:0]  sd_ba, sd_dqm;
wire [12:0] sd_a;
wire [15:0] sd_dq_o, sd_dq_i;

// two ports, the fewest the controller takes; port 1 stands idle
wire [1:0]   p_ack;
wire [127:0] p_dout;
assign rd_ack  = p_ack[0];
assign rd_dout = p_dout[63:0];

cave_sdram #(
    .COL_BITS(10), .NP(2), .URGENT(2'b00), .T_REFI(700), .REF_DEFER(256), .T_RC(11),
    .INIT_NOP(2000), .ACK_HOLD(1)          // the power-up wait, shortened
) u_sdram (
    .clk(clk), .rst_n(~rst), .ready(mem_ready),
    .rd_lat_sel(2'd3),                     // CL+3, the model's depth; the card's is CL+2
    .ref_restart(1'b0),
    .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
    .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm),
    .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_din(wr_din), .wr_be(wr_be), .wr_ack(wr_ack),
    .p_req({1'b0, ldr_rd_req | rd_req}), .p_addr({{AW{1'b0}}, ldr_rd_req ? ldr_rd_addr : rd_addr}),
    .p_dout(p_dout), .p_ack(p_ack)
);

sdram_model #(.COL_BITS(10), .T_RC(11), .T_REFI(700)) u_dram (
    .clk(clk), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n),
    .cas_n(sd_cas_n), .we_n(sd_we_n), .ba(sd_ba), .a(sd_a),
    .dqm(sd_dqm), .dq_i(sd_dq_o), .dq_oe_i(sd_dq_oe),
    .dq_o(sd_dq_i), .dq_oe_o(),
    .violations(violations), .v_flags(),
    .reads_served(), .writes_served()
);

endmodule

`default_nettype wire
