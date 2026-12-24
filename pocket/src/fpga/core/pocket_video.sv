// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — board video (28 MHz + ce_pix) to the APF
// video bus (7 MHz pixel clock)
//
// THREE THINGS, KEPT APART
//
// 1. Getting each pixel from the 28 MHz domain into the 7 MHz one exactly
//    once.
//
//    Both clocks come from one PLL and one VCO (756 MHz, /27 and /108), so a
//    7 MHz rising edge always coincides with a 28 MHz rising edge. That makes
//    this a SYNCHRONOUS crossing, timed by the fitter like any other path —
//    there is no synchroniser here and none is wanted.
//
//    What the PLL cannot promise is WHICH of the four 28 MHz edges in a pixel
//    the 7 MHz edge lands on: ce_pix is the board's own divide-by-four, and
//    its counter starts wherever reset leaves it. So the pixel is captured
//    into `hold` on ce_pix and held for all four cycles, and the 7 MHz edge
//    samples `hold` wherever it falls. Both run at exactly one event per
//    142.9 ns, so every pixel is sampled once — never dropped, never doubled —
//    whatever the phase. The phase only moves the latency, by up to one pixel.
//    The one alignment that needs thought, a 7 MHz edge on the same edge that
//    reloads `hold`, sees the OLD pixel, deterministically, because that is
//    an ordinary hold-time check the fitter closes.
//
// 2. Meeting the APF's rules for the bus (Analogue: Bus Communication, VIDEO).
//
//      - VS is a single-cycle pulse once per frame, HS a single-cycle pulse
//        once per line: the board's levels are turned into rising-edge pulses.
//      - "HS may not be immediately sent until 3 cycles after VS": the board
//        raises vsync and hsync hundreds of pixels apart, so this never binds
//        on its timing; it is enforced anyway, by holding an HS back until
//        the third cycle after VS.
//      - DE high for the whole active line and RGB zero whenever DE is low,
//        but for (3).
//
// 3. Choosing the scaler mode (video.json's scaler_modes) by game: on the
//    first blanking pixel after DE falls the RGB bus carries the "set scaler
//    slot" word, the slot in bits 15:13 and function 0 in bits 2:0. It takes
//    effect the next frame; sent every line, it simply stays set.
//
//      0  320 x 240 as the board draws it: Uo Poko, Sailor Moon, Power
//         Instinct 2 and Gogetsuji Legends, and the vertical games at Tate
//         (left)
//      1  the same turned to stand upright: the vertical games
//      2  320 x 224: Gaia Crusaders and Thunder Heroes
//      3  slot 0 turned half round: the vertical games at Tate (right)
//      4  322 x 241, slot 0's picture in the underscan border (4)
//      5  322 x 241, slot 2's in it
//
// 4. Underscan, for CRTs (Core Settings, `underscan`), for the wide games
//    only: Uo Poko, Gaia Crusaders, Thunder Heroes, Power Instinct 2,
//    Gogetsuji Legends and Sailor Moon (game ids 4, 6, 7, 8 and 10). Through the Analogue DAC the Pocket builds the CRT's
//    raster itself and fills it with the frame DE carries, so a television's
//    overscan hides what a game draws near the frame's edges. What the
//    Pocket does with a larger frame was found on a CRT (Dec 2026): up to
//    240 lines it takes the frame line for line at full size, and past 240 it
//    shrinks it by steps, 241 lines asking for the smallest. So the border is
//    whatever makes the frame 241 lines, and one dot each side:
//
//      320 x 240   1 line at the top                                slot 4
//      320 x 224   8 lines at the top, 9 at the bottom                   5
//
//    Both slots are 4:3, so a CRT gets the frame at its full width and the
//    black at the sides is as thin on a 224-line picture as on a 240-line
//    one. In the frame's own shape, 106:85, slot 5 came out narrower and with
//    too much black.
//
//    The board's line is 448 dots, the picture on the first 320 and hsync on
//    356-383, so the border's dots are 320 and 447 and hsync is 35 dots clear
//    of one and 63 of the other. Its frame is 272 lines. A 240-line picture
//    has vsync on 252-254 and its top border on 271; a 224-line one has its
//    bottom border on 224-232, vsync on 248-250 and its top border on
//    264-271. Dots and lines are counted from the picture's own first dot
//    (hblank falling) and first line (the first out of vblank). The setting
//    is taken as vsync rises, where the Pocket's frame starts and the border
//    is not, so a frame never changes size part way; a reset of the board
//    drops it until the next vsync, by when the lines are counted again.

`default_nettype none

module pocket_video (
    input  wire        clk,            // 28 MHz board video clock
    input  wire        rst,            // the board's reset (clk)
    input  wire        ce_pix,
    input  wire        hs, vs, hblank, vblank,
    input  wire [7:0]  r, g, b,
    input  wire [3:0]  game,           // the game id (clk)
    input  wire [1:0]  rot,            // Screen Rotation: 0 Upright, 1 Tate (left), 2 Tate (right) (clk)
    input  wire        underscan,      // a black border round the wide games (clk)

    input  wire        clk_vid,        // 7 MHz, same PLL as clk
    output reg  [23:0] video_rgb,
    output reg         video_de,
    output reg         video_hs,
    output reg         video_vs,
    output wire        video_skip
);

    // ------------------------------------------------------------ 28 MHz
    wire       short_g = (game == 4'd6);                             // 224 lines
    wire       wide_g  = short_g || (game == 4'd4) || (game == 4'd7) || (game == 4'd8) || (game == 4'd10);

    // hx: this dot's place in the line, 0 = the picture's first dot.
    // vy: this line's place in the frame, 0 = the picture's first line.
    reg  [8:0] hx = 9'd0, vy = 9'd0;
    // vb_l: vblank as the line before began (it falls in the blanking between
    // two lines, 64 dots before the picture's first dot).
    reg        hb_d = 1'b1, vb_l = 1'b1, vs_d = 1'b0;
    reg        on = 1'b0;                                            // the border, for this frame

    localparam [8:0] H_LAST = 9'd447, V_LAST = 9'd271;               // the board's line and frame
    wire [8:0] b_end = short_g ? 9'd233 : 9'd240;                    // the frame's lines: 0 to b_end-1
    wire [8:0] t_beg = short_g ? 9'd264 : 9'd271;                    // and t_beg to V_LAST

    wire       line0 = hb_d & ~hblank;                               // the picture's first dot
    wire [8:0] hx_n  = line0 ? 9'd0 : hx + 9'd1;
    wire       frm0  = line0 & ~vblank & vb_l;                       // ... of its first line
    wire [8:0] vy_n  = frm0 ? 9'd0 : line0 ? vy + 9'd1 : vy;
    wire       on_n  = (vs & ~vs_d) ? (underscan & wide_g) : on;

    wire       pic   = ~(hblank | vblank);
    // the left border comes at the end of the line before its own
    wire       left  = (hx_n == H_LAST);
    wire [8:0] vl    = !left ? vy_n : (vy_n == V_LAST) ? 9'd0 : vy_n + 9'd1;
    wire       b_de  = (left || hx_n <= 9'd320) && (vl < b_end || vl >= t_beg);

    reg [23:0] hold_rgb;
    reg        hold_de, hold_hs, hold_vs;

    always @(posedge clk) begin
        if (ce_pix) begin
            hb_d <= hblank;
            if (line0) vb_l <= vblank;
            vs_d <= vs;
            hx   <= hx_n;
            vy   <= vy_n;
            on   <= on_n;

            hold_rgb <= pic ? {r, g, b} : 24'd0;
            hold_de  <= on_n ? b_de : pic;
            hold_hs  <= hs;
            hold_vs  <= vs;
        end
        if (rst) begin
            on <= 1'b0;
            if (on) hold_de <= 1'b0;       // ce_pix stops in reset: no border dot held through it
        end
    end

    // the slot changes between frames with `on`, no line's DE falling there
    wire [2:0] slot = on           ? (short_g ? 3'd5 : 3'd4) :
                      short_g      ? 3'd2 :
                      wide_g       ? 3'd0 :
                      rot == 2'd1  ? 3'd0 :
                      rot == 2'd2  ? 3'd3 : 3'd1;

    // ------------------------------------------------------------- 7 MHz
    reg [23:0] s_rgb;
    reg        s_de, s_hs, s_vs;
    reg        s_hs_d, s_vs_d;
    reg [1:0]  since_vs;               // saturates at 3
    reg        hs_pend;

    always @(posedge clk_vid) begin
        s_rgb  <= hold_rgb;
        s_de   <= hold_de;
        s_hs   <= hold_hs;
        s_vs   <= hold_vs;
        s_hs_d <= s_hs;
        s_vs_d <= s_vs;

        video_vs <= s_vs & ~s_vs_d;
        if (s_vs & ~s_vs_d) since_vs <= 2'd0;
        else if (since_vs != 2'd3) since_vs <= since_vs + 2'd1;

        // An HS that would land inside the three cycles after VS waits for
        // the third. `since_vs` is the count as of the previous cycle, so
        // `since_vs >= 2` here means this HS goes out three cycles after the
        // VS pulse.
        video_hs <= 1'b0;
        if ((s_hs & ~s_hs_d) || hs_pend) begin
            if (since_vs >= 2'd2 && !(s_vs & ~s_vs_d)) begin
                video_hs <= 1'b1;
                hs_pend  <= 1'b0;
            end else begin
                hs_pend  <= 1'b1;
            end
        end

        video_de  <= s_de;
        video_rgb <= s_de ? s_rgb :
                     video_de ? {8'd0, slot, 13'd0} :   // DE has just fallen
                     24'h000000;
    end

    assign video_skip = 1'b0;

    initial begin
        since_vs = 2'd3;
        hs_pend  = 1'b0;
    end

endmodule

`default_nettype wire
