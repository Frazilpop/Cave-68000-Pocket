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
// Rapid shot is button 1 pressed on one frame and released on the next,
// toggled once a frame at the end of vblank. The games read their buttons
// once a frame, each at its own point in it, so they see a new press every
// other frame, the fastest they can use: in MAME's ddonpach that is shots and
// never the laser, the same score as two frames on and two off. A wins:
// button 1 is A or the rapid press, so A and the rapid key together are the
// button held. A player's phase rests pressed while that player's rapid key
// is up, so the key fires on the frame it is pressed. The phase is flipped at
// the end of vblank, clear of the reads made as vblank begins (ddonpach's, in
// its interrupt).
//
// The Rapid Shot setting (rapid) says which key is rapid shot:
//   0  R (key[9], trig_r1), the default
//   1  X (key[6]); X is then no longer button 3
//   2  R and X, either; X is no longer button 3
//   3  Off: R does nothing, X is button 3
// The beat 'em ups play with button 3 (game ids 6, Gaia Crusaders and Thunder
// Heroes, and 10, Sailor Moon), so there X is always button 3 and R is rapid
// shot at every setting but Off. The shooters keep the setting as it is, even
// those with a button 3 in their input test (Guwange's goes unused).
//
// rot turns player 1's D-pad to the game's directions in Tate (0 as it is,
// 1 Tate (left), 2 Tate (right)); core_top says when it applies.

`default_nettype none

module pocket_inputs (
    input  wire        clk,
    input  wire [15:0] k1, k2,        // the players' controls, on clk
    input  wire [1:0]  rot,           // player 1's D-pad turn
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

    reg  beatem = 1'b0;               // a game that plays with button 3
    always @(posedge clk) beatem <= (game == 4'd6 || game == 4'd10);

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

    wire [1:0] b1 = rk & phase;
    wire [1:0] b3 = {k2[6], k1[6]} & {2{!on_x}};

    assign p1    = {k1[7], b3[0], k1[5], k1[4] | b1[0], dpad_turn(k1[3:0], rot)};
    assign p2    = {k2[7], b3[1], k2[5], k2[4] | b1[1], k2[3:0]};
    assign coin  = {k2[14], k1[14]};
    assign start = {k2[15], k1[15]};
endmodule
