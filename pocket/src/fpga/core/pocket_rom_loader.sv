// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — APF data slot -> SDRAM, and `rom_loaded`
//
// The .rom image is loaded by APF at bridge address 0, four bytes per bridge
// write, on clk_74a. Byte n of the file goes to SDRAM byte n, so SDRAM word w = {byte 2w+1, byte 2w}.
//
// THREE STAGES, EACH FOR ONE REASON
//
// 1. data_loader (agg23, MIT, third_party/pocket-utils) crosses the bridge
//    writes into the core clock's domain (96 MHz) through a dcfifo and splits each 32-bit
//    write into two 16-bit words, low half first, at byte addresses 4k and
//    4k+2. With bridge_endian_little = 0 it byte-swaps first, so the low half
//    is {byte 4k+1, byte 4k} — exactly the SDRAM word the layout asks for.
//
// 2. A small FIFO, because data_loader has no back-pressure. It emits a word
//    every WRITE_MEM_CLOCK_DELAY cycles whether or not anything is ready for
//    it, while an SDRAM write occasionally waits behind a refresh or a row
//    change. APF delivers about one bridge word per microsecond (~96 core
//    cycles, two SDRAM words), so eight entries is generous; overflow is
//    counted rather than assumed away.
//
// 3. The writer, on the SDRAM controller's write port: request held as a
//    level until the one-cycle acknowledge, then dropped for at least one
//    cycle so the controller sees a fresh rising edge for the next word (it
//    latches on the edge — see kaneko_sdram's REQUEST CONTRACT).
//
// The board snoops every word as it is ACKNOWLEDGED (dl_wr/dl_addr/dl_data),
// i.e. once it is really in SDRAM, so anything the board derives from the
// stream describes what the memory holds.
//
// WHEN IS THE ROM LOADED
//
// APF sends [008F Data slot access all complete] after its last slot write
// (core_bridge_cmd raises dataslot_allcomplete). That command arrives over the
// same bridge, several bridge transactions after the last data word, so by
// the time it is seen here the data is already in the FIFOs or written. It is
// still not trusted alone: rom_loaded waits for the command AND an empty
// pipeline held for QUIET cycles. Once high it stays high — APF clears
// allcomplete again for the shutdown read-out, and the ROM is still there.
//
// AIR GALLET'S AND SAILOR MOON'S FILES (UNPACK, the Z80 bitstream only)
//
// Their files come in two kinds, and both leave SDRAM the same. The first
// kind (1.2.1 and before) holds the graphics as the board reads them. The
// second holds the chips as they are, which an MRA can describe, and says so
// with a marker word at byte 0x080000 (1 Air Gallet, 2 Sailor Moon), a place
// the first kind leaves zero. The marker is read on every load (word 0
// clears it), is written to SDRAM as zero, and with it:
//
//   - the 6-bit layer (layer2): each word is {d, p}, p the four-bit ROM's
//     byte, d the two-bit ROM's byte, the same d in both words of a pair.
//     The high byte becomes {d[1:0], 00, d[3:2], 00} at an even word and
//     {d[5:4], 00, d[7:6], 00} at an odd one: MAME's sailormn_unpack_tiles
//     and the board's 8bpp form (build_rom.py's board_6bpp) in one.
//   - Sailor Moon's sprites, still encrypted: the word at region offset r
//     goes to the offset sailormn_decrypt_cb would move it to, bits 19..1
//     of the byte address swapped and 0x950c4 XORed in (wires and an XOR).
//
// The words of the second kind are rearranged between the FIFO and the
// writer, so the snoop (dl_*) sees what SDRAM holds. A save state's header
// keeps a running sum of the snooped words in order, and Sailor Moon's
// sprites arrive out of address order, so those words are not snooped as
// they are written: once the file is in, the loader reads the sprite region
// back from SDRAM on read port `rd_*` in address order and snoops it then,
// before rom_loaded rises. The sprites are the file's last region, so the
// board sees the same words in the same order from either kind of file.
//
// POWER INSTINCT 2'S AND GOGETSUJI LEGENDS' (TILES, their bitstream only)
//
// Their files hold the sprite ROMs as they are, whose words are out of order
// within each 128-byte tile (cave.cpp's pwrinst2_decrypt_cb). A word is
// written, and snooped, at its place in the tile: six address bits swapped.
// The sprites are the file's last region, from 0x11a0080.

`default_nettype none

module pocket_rom_loader #(
    parameter int unsigned SDR_AW = 25,
    parameter int unsigned QUIET  = 1024,
    parameter bit          UNPACK = 1'b0,    // Air Gallet's and Sailor Moon's second kind
    parameter bit          TILES  = 1'b0     // Power Instinct 2's and Gogetsuji Legends' sprites
)(
    input  wire              clk_74a,
    input  wire              bridge_wr,
    input  wire              bridge_endian_little,
    input  wire [31:0]       bridge_addr,
    input  wire [31:0]       bridge_wr_data,

    input  wire              clk,            // 96 MHz
    input  wire              rst,            // power-on only
    input  wire              mem_ready,      // SDRAM initialised
    input  wire              allcomplete_s,  // dataslot_allcomplete, synchronised

    // the SDRAM controller's write port (cave_sdram)
    output reg               wr_req,
    output reg  [SDR_AW:1]   wr_addr,
    output reg  [15:0]       wr_din,
    output wire [1:0]        wr_be,
    input  wire              wr_ack,

    // a read port, for Sailor Moon's sprites read back (UNPACK; idle otherwise)
    output reg               rd_req,
    output reg  [SDR_AW:1]   rd_addr,
    input  wire              rd_ack,
    input  wire [63:0]       rd_dout,

    // board snoop
    output reg               dl_wr,
    output wire [SDR_AW:1]   dl_addr,
    output wire [15:0]       dl_data,
    output reg               rom_loaded,

    output reg               overflow        // sticky; for debugging only
);

    // ------------------------------------------------------- 74 -> 96 MHz
    wire        ld_wr;
    wire [27:0] ld_addr;
    wire [15:0] ld_data;

    data_loader #(
        .ADDRESS_MASK_UPPER_4 (4'h0),
        .ADDRESS_SIZE         (28),
        .WRITE_MEM_CLOCK_DELAY(8),
        .WRITE_MEM_EN_CYCLE_LENGTH(1),
        .OUTPUT_WORD_SIZE     (2)
    ) u_loader (
        .clk_74a             (clk_74a),
        .clk_memory          (clk),
        .bridge_wr           (bridge_wr),
        .bridge_endian_little(bridge_endian_little),
        .bridge_addr         (bridge_addr),
        .bridge_wr_data      (bridge_wr_data),
        .write_en            (ld_wr),
        .write_addr          (ld_addr),
        .write_data          (ld_data)
    );

    // ------------------------------------------------------------- FIFO
    localparam int unsigned FW = SDR_AW + 16;   // {word address, data}

    reg [FW-1:0] fifo [8];
    reg [3:0]    wp, rp;                         // one extra bit: full vs empty
    wire         f_empty = (wp == rp);
    wire         f_full  = (wp[2:0] == rp[2:0]) && (wp[3] != rp[3]);

    // Byte addresses beyond the SDRAM are dropped rather than wrapped.
    wire in_range = (ld_addr[27:SDR_AW+1] == '0);

    always @(posedge clk) begin
        if (rst) begin
            wp       <= '0;
            overflow <= 1'b0;
        end else if (ld_wr && in_range) begin
            if (f_full) overflow <= 1'b1;
            else begin
                fifo[wp[2:0]] <= {ld_addr[SDR_AW:1], ld_data};
                wp <= wp + 4'd1;
            end
        end
    end

    // ------------------------------------------- the second kind (UNPACK)
    //
    // Word addresses ([SDR_AW:1]) of CaveGameConfig's regions, 0x80 bytes of
    // EEPROM included: layer2 at 0xb80080 (Air Gallet) and 0xc80080 (Sailor
    // Moon), each running up to the sprites at 0xf80080 and 0x2080080; Sailor
    // Moon's 4 MB of sprites end the file.
    localparam [SDR_AW:1] W_MARK   = 'h040000;
    localparam [SDR_AW:1] W_AG_L2  = 'h5C0040, W_AG_SPR = 'h7C0040;
    localparam [SDR_AW:1] W_SM_L2  = 'h640040, W_SM_SPR = 'h1040040, W_SM_END = 'h1240040;

    // The FIFO's head goes through two registers on its way to the writer:
    // s1 (the word as it came, with where it is), s2 (the word as SDRAM is to
    // hold it, and whether it is snooped now). A word comes every ~48 clocks,
    // so the two cost nothing but their latency.
    reg  [1:0]        mode;                     // 0 the first kind, 1 Air Gallet, 2 Sailor Moon
    reg               s1_v, s2_v;
    reg  [SDR_AW:1]   s1_addr, s2_addr;
    reg  [15:0]       s1_data, s2_data;
    reg               s1_mark, s1_l2, s1_spr, s2_snoop;
    reg  [20:0]       s1_rel;                   // word offset in the sprite region
    wire [SDR_AW:1]   f_addr = fifo[rp[2:0]][FW-1:16];
    wire [15:0]       f_data = fifo[rp[2:0]][15:0];
    wire              s1_take = UNPACK && !f_empty && !s1_v;
    wire              s2_take = UNPACK && s1_v && !s2_v;

    // the 6-bit layer's high byte from the two-bit ROM's byte d
    wire [7:0] l2_d  = s1_data[15:8];
    wire [7:0] l2_hi = s1_addr[1] ? {l2_d[5:4], 2'b00, l2_d[7:6], 2'b00}
                                  : {l2_d[1:0], 2'b00, l2_d[3:2], 2'b00};
    // sailormn_decrypt_cb on a word offset: bit (b-1) of the new offset is
    // bit 18-k of the old, b = SAILORMN_SPRITE_BITS[k] (build_rom.py), then
    // 0x950c4 >> 1 XORed in; bits 20:19 (the megabyte) stay
    wire [20:0] spr_rel = {s1_rel[20:19],
                           {s1_rel[1],  s1_rel[4],  s1_rel[9],  s1_rel[10], s1_rel[18], s1_rel[6],
                            s1_rel[12], s1_rel[16], s1_rel[14], s1_rel[17], s1_rel[0],  s1_rel[3],
                            s1_rel[5],  s1_rel[15], s1_rel[7],  s1_rel[2],  s1_rel[11], s1_rel[8],
                            s1_rel[13]} ^ 19'h4A862};

    // TILES: the word's place in its 64 (the region starts on a tile's edge)
    localparam [SDR_AW:1] W_PI_SPR = 'h8D0040;
    wire [SDR_AW:1]   t_addr = TILES && f_addr >= W_PI_SPR ?
                               {f_addr[SDR_AW:7], f_addr[2], f_addr[4], f_addr[6], f_addr[1], f_addr[3], f_addr[5]} : f_addr;

    // the sprite region read back, in address order (Sailor Moon's second kind)
    reg               rb_need, rb_on, rb_have, rb_gap;
    reg  [1:0]        rb_j;
    reg  [63:0]       rb_line;
    reg  [SDR_AW:1]   rb_waddr;                 // the word being snooped
    reg  [15:0]       rb_word;

    // ----------------------------------------------------------- writer
    assign wr_be   = 2'b11;
    assign dl_addr = (UNPACK && rb_on) ? rb_waddr : wr_addr;
    assign dl_data = (UNPACK && rb_on) ? rb_word  : wr_din;

    reg [$clog2(QUIET+1)-1:0] quiet;
    reg                       acked;            // the cycle wr_req spends low after an ack
    reg                       snoop;            // the word being written is snooped (s2_snoop)
    wire                      busy = !f_empty || wr_req || ld_wr || (UNPACK && (s1_v || s2_v || rb_on));

    always @(posedge clk) begin
        dl_wr <= 1'b0;
        acked <= 1'b0;
        if (rst) begin
            rp         <= '0;
            wr_req     <= 1'b0;
            quiet      <= '0;
            rom_loaded <= 1'b0;
            snoop      <= 1'b1;
            mode       <= 2'd0;
            s1_v       <= 1'b0;
            s2_v       <= 1'b0;
            rb_need    <= 1'b0;
            rb_on      <= 1'b0;
            rd_req     <= 1'b0;
        end else begin
            if (wr_req) begin
                if (wr_ack) begin
                    wr_req <= 1'b0;     // low for at least this one cycle
                    acked  <= 1'b1;
                    dl_wr  <= snoop;
                end
            end else if (!UNPACK && !f_empty && mem_ready && !acked) begin
                {wr_addr, wr_din} <= {t_addr, f_data};
                rp     <= rp + 4'd1;
                wr_req <= 1'b1;
            end else if (UNPACK && s2_v && mem_ready && !acked) begin
                wr_addr <= s2_addr;
                wr_din  <= s2_data;
                snoop   <= s2_snoop;
                s2_v    <= 1'b0;
                wr_req  <= 1'b1;
            end

            if (UNPACK) begin
                // s1: the FIFO's head, where it falls; the marker read here
                if (s1_take) begin
                    rp      <= rp + 4'd1;
                    s1_v    <= 1'b1;
                    s1_addr <= f_addr;
                    s1_data <= f_data;
                    s1_mark <= f_addr == W_MARK && (f_data == 16'd1 || f_data == 16'd2);
                    s1_l2   <= mode == 2'd1 ? (f_addr >= W_AG_L2 && f_addr < W_AG_SPR)
                             : mode == 2'd2 ? (f_addr >= W_SM_L2 && f_addr < W_SM_SPR) : 1'b0;
                    s1_spr  <= mode == 2'd2 && f_addr >= W_SM_SPR && f_addr < W_SM_END;
                    s1_rel  <= f_addr[21:1] - W_SM_SPR[21:1];
                    if (f_addr == '0) begin                 // a load's first word
                        mode    <= 2'd0;
                        rb_need <= 1'b0;
                    end
                    if (f_addr == W_MARK) begin
                        mode    <= (f_data == 16'd1 || f_data == 16'd2) ? f_data[1:0] : 2'd0;
                        rb_need <= f_data == 16'd2;
                    end
                end
                // s2: the word as SDRAM is to hold it
                if (s2_take) begin
                    s1_v     <= 1'b0;
                    s2_v     <= 1'b1;
                    s2_addr  <= s1_spr ? W_SM_SPR + {{(SDR_AW-21){1'b0}}, spr_rel} : s1_addr;
                    s2_data  <= s1_mark ? 16'd0 : s1_l2 ? {l2_hi, s1_data[7:0]} : s1_data;
                    s2_snoop <= !s1_spr;
                end

                // the sprites read back once the file is in, a line at a time,
                // each word snooped two clocks apart
                if (rb_on) begin
                    if (rd_req) begin
                        if (rd_ack) begin
                            rd_req  <= 1'b0;
                            rb_line <= rd_dout;
                            rb_have <= 1'b1;
                            rb_j    <= 2'd0;
                            rb_gap  <= 1'b0;
                        end
                    end else if (rb_have) begin
                        rb_gap <= !rb_gap;
                        if (!rb_gap) begin
                            dl_wr    <= 1'b1;
                            rb_waddr <= rd_addr + {{(SDR_AW-2){1'b0}}, rb_j};
                            rb_word  <= rb_line[16*rb_j +: 16];
                            rb_j     <= rb_j + 2'd1;
                            if (rb_j == 2'd3) rb_have <= 1'b0;
                        end
                    end else if (!dl_wr) begin
                        if (rd_addr + 'd4 == W_SM_END) begin
                            rb_on   <= 1'b0;
                            rb_need <= 1'b0;
                        end else begin
                            rd_addr <= rd_addr + 'd4;
                            rd_req  <= 1'b1;
                        end
                    end
                end else if (rb_need && allcomplete_s && !busy && quiet == QUIET[$bits(quiet)-1:0]) begin
                    rb_on   <= 1'b1;
                    rb_have <= 1'b0;
                    rd_addr <= W_SM_SPR;
                    rd_req  <= 1'b1;
                end
            end

            if (!allcomplete_s || busy)
                quiet <= '0;
            else if (quiet != QUIET[$bits(quiet)-1:0])
                quiet <= quiet + 1'b1;
            else if (!(UNPACK && rb_need))
                rom_loaded <= 1'b1;
        end
    end

endmodule

`default_nettype wire
