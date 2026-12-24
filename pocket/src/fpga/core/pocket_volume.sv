// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — the Volume setting's gain
//
// The board's speaker gain (cave68000's snd_gain, 1024 = 1.0) from the
// Volume setting and the game. One module so that the simulation
// (sim/ddonpach --pocket, --volume) runs the same table the Pocket does.
//
//   volume 0  Balanced, the default: a gain a game (its family: the clones
//             share it) that brings the games near each other, measured as
//             BS.1770 integrated loudness over MAME's attract and a few
//             minutes of play, and all of them 4 dB under DoDonPachi's own
//             level: the board is mixed hotter than most arcade boards, and
//             stood out as the loudest beside the Pocket's other cores.
//             Taken before the mix's clamp, so a game turned down loses its
//             clipping too.
//   volume 1  Original: 1.0 for every game, the arcade's levels as MAME mixes
//             them (the board's sound exactly as without the gain)
//
// The gain beside each in decibels. Dangun Feveron, the quietest by far, is
// 5.8 dB up on the rest and no more, so that its loudest sample (16,490 in
// MAME) stayed under full scale before the 4 dB came off. Gaia Crusaders and
// Thunder Heroes are one game id and share a gain.

`default_nettype none

module pocket_volume (
    input  wire        clk,
    input  wire [3:0]  game,          // CaveGameConfig's index
    input  wire        volume,        // the setting: 0 Balanced, 1 Original
    output reg  [11:0] gain = 12'd1024
);
    reg [11:0] balanced;
    always @* begin
        case (game)
        4'd0:    balanced = 12'd1260;   // Dangun Feveron        +1.8 dB
        4'd1:    balanced = 12'd646;    // DoDonPachi            -4.0
        4'd2:    balanced = 12'd646;    // DonPachi              -4.0
        4'd3:    balanced = 12'd544;    // Esprade               -5.5
        4'd4:    balanced = 12'd646;    // Uo Poko               -4.0
        4'd5:    balanced = 12'd646;    // Guwange               -4.0
        4'd6:    balanced = 12'd408;    // Gaia, Thunder Heroes  -8.0
        4'd7:    balanced = 12'd343;    // Power Instinct 2      -9.5
        4'd8:    balanced = 12'd306;    // Gogetsuji Legends    -10.5
        4'd9:    balanced = 12'd485;    // Air Gallet            -6.5
        4'd10:   balanced = 12'd513;    // Sailor Moon           -6.0
        default: balanced = 12'd646;
        endcase
    end
    always @(posedge clk) gain <= volume ? 12'd1024 : balanced;
endmodule

`default_nettype wire
