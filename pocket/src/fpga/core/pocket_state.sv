// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — save states between the Pocket's bridge
// and the board's state window (rtl/top/cave68000_state.sv)
//
// Saving: Savestate Start asks the board for its clean point; ok once frozen,
// an error if the board finds none (it looks for 120 frames). The Pocket then
// reads the file from the 0x4 window. The bridge gives back what the read
// before it fetched (apf/io_bridge_peripheral.v) and can read a pair every 75
// clocks of clk_74a, so reads are answered from a pair of words held ready:
// each read takes the pair fetched ahead and starts the next (a word is 13
// clocks of clk_cpu, the board's window's pace). The same address read again,
// as the Pocket does, is answered from the pair it had, with no new word
// fetched. After the last pair, or when the reads stop (2 s; 5 s before the
// first), the game goes on.
//
// Loading: the file comes before Savestate Load. Every word goes to the
// board, which checks the first 16 against itself and its ROM and, if they
// match, stops for the rest (ss_loading). Savestate Load then lets it go. A
// file whose header does not match leaves the game running, the rest of its
// words going nowhere, and Savestate Load answers with an error. Once a header
// has matched, part of a state is in the board and it can't go on from that:
// if the file stops short of its last word, or a second file comes over it,
// or the board can't put it back, Savestate Load answers with an error and
// the game starts again (abort_rst: the board and its engine reset). So it does
// when the Pocket gives the file up and sends neither a word nor Savestate
// Load for 5 s.
//
// The board's reset (game_rst): the Pocket's and the menu's Reset Game, but
// for these. A load holds them off until it has let go and the Pocket's
// reset has ended: a wake's file comes while the Pocket still holds the core
// in reset. (A Reset Game under it is lost: the game that asked is gone.) A
// save holds them off from Savestate Start until the game goes on, and gives
// a reset asked for meanwhile then: one between the 68000's stop and the
// read-out's end would be saved over. A reset under way when the save is asked
// for runs its course first.
//
// Words are big-endian in the file. The bridge's words are as data_loader's
// with bridge_endian_little 0: {first word, second word}.

`default_nettype none

module pocket_state #(
    parameter [31:0] SIZE = 32'h0005_0000   // the file, bytes
) (
    input  wire        clk_74a,
    input  wire        clk,                 // clk_cpu, 32 MHz: the board's window

    input  wire        bridge_endian_little,
    input  wire [31:0] bridge_addr,
    input  wire        bridge_rd,
    output reg  [31:0] bridge_rd_data = 0,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_wr_data,

    input  wire        savestate_start,
    output wire        savestate_start_ack,
    output wire        savestate_start_busy,
    output wire        savestate_start_ok,
    output wire        savestate_start_err,

    input  wire        savestate_load,
    output wire        savestate_load_ack,
    output wire        savestate_load_busy,
    output wire        savestate_load_ok,
    output wire        savestate_load_err,

    input  wire        reset_n,             // clk_74a: the Pocket's reset of the core
    input  wire        host_rst,            // clk: Reset Game
    input  wire        rom_loaded,          // clk: the ROM is in, the board loaded

    // the board's state window (clk)
    output reg         ss_save = 0,
    output reg         ss_go = 0,
    input  wire  [1:0] ss_status,
    input  wire        ss_loading,
    output reg  [17:0] ss_addr = 0,
    output reg         ss_rd = 0,
    input  wire [15:0] ss_do,
    output reg         ss_wr = 0,
    output reg  [15:0] ss_di = 0,

    output wire        pause_lift,          // a save or a load under way: the menu's pause lifted
    output wire        load_blank,          // the board filling, from the header's match until the load lets go
    output reg         game_rst = 1,        // the board's reset
    output reg         abort_rst = 0        // the engine's, with it: a load that can't be finished
);

localparam [16:0] PAIRS  = SIZE[18:2];      // the file in the bridge's words
localparam [17:0] LAST   = SIZE[18:1] - 18'd1;   // its last word
localparam [27:0] CLK_2S = 28'd64000000;
localparam [27:0] CLK_5S = 28'd160000000;
localparam [4:0]  WORD   = 5'd12;           // a word every 13 clocks
localparam [16:0] RST    = 17'd64000;       // a reset given here: 2 ms

// ---- the commands, from clk_74a ----

reg ack_start = 0, ack_load = 0;
reg start_busy = 0, start_ok = 0, start_err = 0;
reg load_busy = 0, load_ok = 0, load_err = 0;

wire start_s, load_s, reset_n_s;
synch_3 #(.WIDTH(3)) cmd_s (.i({savestate_start, savestate_load, reset_n}),
    .o({start_s, load_s, reset_n_s}), .clk(clk), .rise(), .fall());
synch_3 #(.WIDTH(8)) flags_s (
    .i({ack_start, start_busy, start_ok, start_err, ack_load, load_busy, load_ok, load_err}),
    .o({savestate_start_ack, savestate_start_busy, savestate_start_ok, savestate_start_err,
        savestate_load_ack, savestate_load_busy, savestate_load_ok, savestate_load_err}),
    .clk(clk_74a), .rise(), .fall());

// ---- the reads, from clk_74a ----

reg        rd_d = 0, kick_t = 0;
reg [16:0] kick_a = 0;
reg        kick_in = 0;
always @(posedge clk_74a) begin
    rd_d <= bridge_rd;
    if (bridge_rd & ~rd_d && bridge_addr[31:28] == 4'h4) begin
        kick_a  <= bridge_addr[18:2];
        kick_in <= bridge_addr[27:19] == 0 && bridge_addr[18:2] < PAIRS;
        kick_t  <= ~kick_t;
    end
end

// the pair on the bus: steady from bus_t's change until the next read
reg  [31:0] bus_d = 0;
reg         bus_t = 0, bus_t_d = 0;
wire        bus_t_s;
synch_3 bus_s (.i(bus_t), .o(bus_t_s), .clk(clk_74a), .rise(), .fall());
always @(posedge clk_74a) begin
    bus_t_d <= bus_t_s;
    if (bus_t_s != bus_t_d)
        bridge_rd_data <= bridge_endian_little ?
            {bus_d[7:0], bus_d[15:8], bus_d[23:16], bus_d[31:24]} : bus_d;
end

wire kick_s;
reg  kick_d = 0;
synch_3 kick_sync (.i(kick_t), .o(kick_s), .clk(clk), .rise(), .fall());
wire kick = kick_s != kick_d;

// ---- the writes ----

wire        ld_we;
wire [18:0] ld_addr;
wire [15:0] ld_data;

data_loader #(
    .ADDRESS_MASK_UPPER_4(4'h4),
    .ADDRESS_SIZE(19),
    .WRITE_MEM_CLOCK_DELAY(13),             // the window's pace
    .OUTPUT_WORD_SIZE(2)
) state_loader (
    .clk_74a(clk_74a),
    .clk_memory(clk),

    .bridge_wr(bridge_wr),
    .bridge_endian_little(bridge_endian_little),
    .bridge_addr(bridge_addr),
    .bridge_wr_data(bridge_wr_data),

    .write_en(ld_we),
    .write_addr(ld_addr),
    .write_data(ld_data)
);

wire [17:0] ld_w = ld_addr[18:1];
wire [15:0] ld_d = {ld_data[7:0], ld_data[15:8]};   // the file's first byte is data_loader's [7:0]

// ---- the machine ----

localparam B_IDLE = 0, B_SEEK = 1, B_READ = 2, B_UNWIND = 3, B_LOADING = 4, B_LGO = 5, B_LRUN = 6;
reg   [2:0] st = B_IDLE;
reg         start_d = 0, load_d = 0;
reg   [2:0] ack_dly_s = 0, ack_dly_l = 0;
reg  [27:0] tmr = 0;
reg         rd_any = 0, all_read = 0;

// the words: a pair being fetched, the pair fetched ahead, the pair on the bus
reg         eng_busy = 0, eng_half = 0;
reg   [4:0] eng_cnt = 0;
reg  [16:0] eng_a = 0;
reg  [15:0] eng_w0 = 0;
reg         nxt_ok = 0, cur_ok = 0, want = 0;
reg  [16:0] nxt_a = 0, cur_a = 0, want_a = 0;
reg  [31:0] nxt_d = 0, cur_d = 0;

wire [16:0] fetch_a = cur_ok ? cur_a + 1'd1 : 17'd0;
wire        reading = st == B_READ || st == B_UNWIND;

// the load's file
reg         ld_last = 0, ld_twice = 0, load_pend = 0, fail = 0;
reg   [5:0] ld_quiet = 0;

// the reset
reg         hold_load = 0, hold_save = 0, give = 0;
reg  [16:0] rst_cnt = 0;
wire        rst_ask = !reset_n_s || host_rst || rst_cnt != 0;

wire        idle_ok = ss_status == 2'd0 || ss_status == 2'd3;   // the game running

assign pause_lift = st != B_IDLE;
assign load_blank = st == B_LOADING || st == B_LGO || st == B_LRUN;

always @(posedge clk) begin
    ss_save <= 0; ss_go <= 0; ss_rd <= 0; ss_wr <= 0;
    start_d <= start_s; load_d <= load_s; kick_d <= kick_s;

    // an ack a few clocks after busy and the old answers are gone, so the
    // command's own result code is the new one; it goes when the command does
    if (ack_dly_s != 0) ack_dly_s <= ack_dly_s - 1'd1;
    if (ack_dly_s == 1) ack_start <= 1;
    if (~start_s) ack_start <= 0;
    if (ack_dly_l != 0) ack_dly_l <= ack_dly_l - 1'd1;
    if (ack_dly_l == 1) ack_load <= 1;
    if (~load_s) ack_load <= 0;

    tmr <= tmr + 1'd1;

    // ---- Savestate Start ----
    if (start_s & ~start_d) begin
        ack_dly_s <= 3'd4;
        start_ok <= 0; start_err <= 0; load_ok <= 0; load_err <= 0;
        if (!abort_rst && ((st == B_IDLE && idle_ok && !ss_loading) || (st == B_LRUN && ss_status == 2'd2))) begin
            start_busy <= 1;
            ss_save <= 1;
            hold_save <= 1;
            tmr <= 0;
            rd_any <= 0; all_read <= 0; want <= 0; nxt_ok <= 0; cur_ok <= 0;
            st <= B_SEEK;
        end
        else start_err <= 1;
    end

    // ---- Savestate Load ----
    if (load_s & ~load_d) begin
        ack_dly_l <= 3'd4;
        start_ok <= 0; start_err <= 0; load_ok <= 0; load_err <= 0;
        if (st == B_LOADING && !fail) begin
            load_busy <= 1;
            load_pend <= 1;
        end
        else load_err <= 1;
    end

    // ---- the file coming in: every word to the board, which checks the header ----
    if (&ld_quiet == 0) ld_quiet <= ld_quiet + 1'd1;
    if (ld_we) begin
        ld_quiet <= 0;
        tmr <= 0;
        if (st == B_LOADING) begin
            // (a second file over it would go in with its header unchecked)
            if (ld_w == 0) ld_twice <= 1;
        end
        else if (ld_w == 0) begin ld_last <= 0; ld_twice <= 0; end
        if (st == B_LOADING ? ld_w <= LAST && ld_w != 0 && !ld_twice
                            : st == B_IDLE && ld_w < 18'd16 && idle_ok && !abort_rst) begin
            ss_addr <= ld_w;
            ss_di <= ld_d;
            ss_wr <= 1;
            if (ld_w == LAST) ld_last <= 1;
        end
    end
    // the header fitted: the board has stopped for the state
    if (st == B_IDLE && ss_loading && !abort_rst) begin
        hold_load <= 1;
        tmr <= 0;
        st <= B_LOADING;
    end

    // ---- the words going out ----
    if (kick) begin
        tmr <= 0;
        if (reading) begin
            rd_any <= 1;
            if (kick_in) begin want <= 1; want_a <= kick_a; end
        end
    end

    if (eng_busy) begin
        eng_cnt <= eng_cnt + 1'd1;
        if (eng_cnt == WORD) begin
            eng_cnt <= 0;
            if (~eng_half) begin
                eng_w0 <= ss_do;
                eng_half <= 1;
                ss_addr <= ss_addr + 1'd1;
                ss_rd <= 1;
            end
            else begin
                nxt_d <= {eng_w0, ss_do};
                nxt_a <= eng_a;
                nxt_ok <= 1;
                eng_busy <= 0;
            end
        end
    end

    if (want && reading) begin
        if (cur_ok && want_a == cur_a) begin
            bus_d <= cur_d;
            bus_t <= ~bus_t;
            want <= 0;
        end
        else if (nxt_ok && want_a == nxt_a) begin
            cur_a <= nxt_a;
            cur_d <= nxt_d;
            cur_ok <= 1;
            nxt_ok <= 0;
            bus_d <= nxt_d;
            bus_t <= ~bus_t;
            want <= 0;
            if (nxt_a == PAIRS - 1'd1) all_read <= 1;
        end
        else if (~eng_busy) begin
            // not the word expected: read from where it asks
            nxt_ok <= 0;
            eng_a <= want_a; eng_half <= 0; eng_cnt <= 0; eng_busy <= 1;
            ss_addr <= {want_a, 1'b0};
            ss_rd <= 1;
        end
    end
    else if (st == B_READ && ~eng_busy && ~nxt_ok && fetch_a != PAIRS) begin
        eng_a <= fetch_a; eng_half <= 0; eng_cnt <= 0; eng_busy <= 1;
        ss_addr <= {fetch_a, 1'b0};
        ss_rd <= 1;
    end

    // ---- where it is ----
    case (st)
    B_SEEK:
        if (tmr >= 28'd4) begin
            if (ss_status == 2'd2) begin
                start_busy <= 0; start_ok <= 1;
                tmr <= 0;
                st <= B_READ;
            end
            else if (ss_status == 2'd3) begin
                start_busy <= 0; start_err <= 1;
                st <= B_IDLE;
            end
        end

    B_READ:
        // the last word read, or the reads stopped: the game goes on
        if (~eng_busy && (all_read || tmr >= (rd_any ? CLK_2S : CLK_5S))) begin
            ss_go <= 1;
            tmr <= 0;
            st <= B_UNWIND;
        end

    B_UNWIND:
        if (tmr >= 28'd4 && (ss_status == 2'd0 || ss_status == 2'd3)) st <= B_IDLE;

    B_LOADING:
        if (load_pend && &ld_quiet) begin
            load_pend <= 0;
            tmr <= 0;
            if (ld_last && !ld_twice) begin
                ss_go <= 1;
                st <= B_LGO;
            end
            else fail <= 1;
        end
        else if (!load_pend && tmr >= CLK_5S) fail <= 1;

    B_LGO:
        if (tmr >= 28'd4) begin
            if (ss_status == 2'd3) fail <= 1;
            else if (ss_status != 2'd1) begin
                load_busy <= 0; load_ok <= 1;
                st <= B_LRUN;
            end
        end

    B_LRUN:
        if (ss_status == 2'd0 || ss_status == 2'd3) st <= B_IDLE;

    default: ;
    endcase

    // a load that can't be finished: the game starts again
    if (fail) begin
        if (load_busy) begin load_busy <= 0; load_err <= 1; end
        fail <= 0;
        load_pend <= 0;
        hold_load <= 0;
        abort_rst <= 1;
        rst_cnt <= RST;
        st <= B_IDLE;
    end

    // ---- the board's reset ----
    if (st == B_IDLE) begin
        if (~(start_s & ~start_d)) hold_save <= 0;
        if (reset_n_s && !(ss_loading && !abort_rst)) hold_load <= 0;
    end
    if (rst_cnt != 0) rst_cnt <= rst_cnt - 1'd1;
    if (rst_cnt == 1) abort_rst <= 0;
    if (hold_save && !game_rst && (host_rst || !reset_n_s)) give <= 1;
    if (give && !hold_save && !hold_load) begin give <= 0; rst_cnt <= RST; end
    game_rst <= rst_ask && !hold_load && (!hold_save || game_rst);

    // the ROM loading: back to the start
    if (!rom_loaded) begin
        st <= B_IDLE;
        hold_load <= 0; hold_save <= 0; give <= 0; abort_rst <= 0; rst_cnt <= 0; fail <= 0;
        ld_last <= 0; ld_twice <= 0; load_pend <= 0;
        want <= 0; eng_busy <= 0; nxt_ok <= 0; cur_ok <= 0;
        start_busy <= 0; load_busy <= 0;
    end
end

endmodule

`default_nettype wire
