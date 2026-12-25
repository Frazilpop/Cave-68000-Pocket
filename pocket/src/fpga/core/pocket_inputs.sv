// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — the players' controls as the board takes them
//
// The two players' controls (cont_key's order, already on clk) made into the
// board's input words, with the D-pad turned for Tate and rapid shot. One
// module so that the simulation (sim/ddonpach --pocket, --keys) runs the same
// code the Pocket does.
//
//   p1/p2 = {b4,b3,b2,b1,right,left,down,up} is exactly key[7:0]:
//   up, down, left, right, A (button 1, shot), B (button 2, bomb), X (button
//   3), Y (button 4, gaia and theroes). Select (key[14]) is the coin, Start
//   (key[15]) is start.
//
// The fighters (game ids 7, Power Instinct 2, and 8, Gogetsuji Legends) have A
// and Y the other way round: their buttons 1-4 are light punch, light kick,
// heavy punch and heavy kick (each pressed in a fight in MAME), so the four in
// a square are the usual layout, punches above kicks and light on the left:
//   Y light punch   X heavy punch
//   B light kick    A heavy kick
// A player with row set has a controller whose buttons are not that square (a
// DB15 stick, an NES or PC Engine pad, on SNAC) and keeps A, B, X, Y as buttons
// 1-4: a stick's own order, and on a pad with only two a punch and a kick.
//
// Rapid shot is button 1 pressed on one frame and released on the next,
// toggled once a frame at the end of vblank. The games read their buttons
// once a frame, each at its own point in it, so they see a new press every
// other frame, the fastest they can use: in MAME's ddonpach that is shots and
// never the laser, the same score as two frames on and two off. A wins:
// button 1 is A (Y in the fighters) or the rapid press, so A and the rapid key
// together are the button held. A player's phase rests pressed while that player's rapid key
// is up, so the key fires on the frame it is pressed. The phase is flipped at
// the end of vblank, clear of the reads made as vblank begins (ddonpach's, in
// its interrupt).
//
// The Rapid Shot setting (rapid) says which key is rapid shot:
//   0  R (key[9], trig_r1), the default
//   1  X (key[6]); X is then no longer button 3
//   2  R and X, either; X is no longer button 3
//   3  Off: R does nothing, X is button 3
// The beat 'em ups and the fighters play with button 3 (game ids 6, Gaia
// Crusaders and Thunder Heroes, 7, Power Instinct 2, 8, Gogetsuji Legends,
// and 10, Sailor Moon), so there X is always button 3 and R is rapid shot at
// every setting but Off. The shooters keep the setting as it is, even
// those with a button 3 in their input test (Guwange's goes unused).
//
// rot turns player 1's D-pad to the game's directions in Tate (0 as it is,
// 1 Tate (left), 2 Tate (right)); core_top says when it applies.
//
// A key reaches the board only once it has been seen up since the board's
// reset. A Dock's controller can report a key down as a core starts, and
// Thunder Heroes reads its buttons at power-on: one held then picks a hidden
// mode (button 1 its test menu, 2 a fight, 3 stage select, 4 a demo), and
// with a controller on in the Dock the game stopped on a screen of tiles,
// with no music, and started with it unplugged (seen 16 Dec 2026). A key
// held through a launch, or a reset, now does nothing until it is let go.

`default_nettype none

module pocket_inputs (
    input  wire        clk,
    input  wire        rst,           // the board's reset, on clk
    input  wire [15:0] k1_in, k2_in,  // the players' controls, on clk
    input  wire [1:0]  rot,           // player 1's D-pad turn
    input  wire [1:0]  row,           // {p2, p1}: buttons not in a square, on clk
    input  wire [1:0]  rapid,         // the Rapid Shot setting, on clk
    input  wire [3:0]  game,          // CaveGameConfig's index, on clk
    input  wire        vb,            // the board's vblank, on clk
    output wire [7:0]  p1, p2,
    output wire [1:0]  coin, start
);
    //                   {right, left, down, up}
    function automatic [3:0] dpad_turn(input [3:0] d, input [1:0] r);
        case (r)
        2'd1:    dpad_turn = {d[1], d[0], d[2], d[3]};   // Tate (left)
        2'd2:    dpad_turn = {d[0], d[1], d[3], d[2]};   // Tate (right)
        default: dpad_turn = d;
        endcase
    endfunction

    // each key let through once it has been seen up since the reset
    reg  [15:0] up1 = 16'd0, up2 = 16'd0;
    always @(posedge clk) begin
        up1 <= rst ? 16'd0 : up1 | ~k1_in;
        up2 <= rst ? 16'd0 : up2 | ~k2_in;
    end
    wire [15:0] k1 = k1_in & up1;
    wire [15:0] k2 = k2_in & up2;

    reg  beatem = 1'b0;               // a game that plays with button 3
    always @(posedge clk) beatem <= (game == 4'd6 || game == 4'd7 || game == 4'd8 || game == 4'd10);

    reg  [1:0] square = 2'b00;        // {p2, p1}: the fighters' layout
    always @(posedge clk) square <= {2{game == 4'd7 || game == 4'd8}} & ~row;

    wire on_r = beatem ? (rapid != 2'd3) : (rapid == 2'd0 || rapid == 2'd2);
    wire on_x = !beatem && (rapid == 2'd1 || rapid == 2'd2);

    //                    {p2, p1}: each player's rapid key held
    wire [1:0] rk = {k2[9] & on_r | k2[6] & on_x,
                     k1[9] & on_r | k1[6] & on_x};

    reg  [1:0] phase = 2'b11;         // {p2, p1}: the rapid press's phase
    reg        vb_q  = 1'b0;
    always @(posedge clk) begin
        vb_q <= vb;
        if (!vb && vb_q) phase <= ~phase;
        if (!rk[0]) phase[0] <= 1'b1;
        if (!rk[1]) phase[1] <= 1'b1;
    end

    wire [1:0] ka = {k2[4], k1[4]}, ky = {k2[7], k1[7]};
    wire [1:0] b1 = (square & ky | ~square & ka) | rk & phase;
    wire [1:0] b4 =  square & ka | ~square & ky;
    wire [1:0] b3 = {k2[6], k1[6]} & {2{!on_x}};

    assign p1    = {b4[0], b3[0], k1[5], b1[0], dpad_turn(k1[3:0], rot)};
    assign p2    = {b4[1], b3[1], k2[5], b1[1], k2[3:0]};
    assign coin  = {k2[14], k1[14]};
    assign start = {k2[15], k1[15]};
endmodule
