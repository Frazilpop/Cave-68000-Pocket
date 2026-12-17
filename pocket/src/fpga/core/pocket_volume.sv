// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — the Volume setting's gain
//
// The board's speaker gain (cave68000's snd_gain, 1024 = 1.0) from the
// Volume setting and the game. One module so that the simulation
// (sim/ddonpach --pocket, --volume) runs the same table the Pocket does.
//
//   volume 0  Balanced, the default: a gain a game (its family: the clones
//             share it) that brings each near DoDonPachi's loudness, measured
//             as BS.1770 integrated loudness over MAME's attract and a few
//             minutes of play. Taken before the mix's clamp, so a game turned
//             down loses its clipping too.
//   volume 1  Original: 1.0 for every game, the arcade's levels as MAME mixes
//             them (the board's sound exactly as without the gain)
//
// The gain beside each in decibels. Dangun Feveron, the quietest by far,
// comes up only as far as its loudest sample allows (MAME's peak 16,490), so
// it never reaches full scale: it stays about 3 LU under the others. Gaia
// Crusaders and Thunder Heroes are one game id and share a gain.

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
        4'd0:    balanced = 12'd1997;   // Dangun Feveron        +5.8 dB
        4'd1:    balanced = 12'd1024;   // DoDonPachi             0
        4'd2:    balanced = 12'd1024;   // DonPachi               0
        4'd3:    balanced = 12'd862;    // Esprade               -1.5
        4'd4:    balanced = 12'd1024;   // Uo Poko                0
        4'd5:    balanced = 12'd1024;   // Guwange                0
        4'd6:    balanced = 12'd646;    // Gaia, Thunder Heroes  -4.0
        4'd9:    balanced = 12'd768;    // Air Gallet            -2.5
        4'd10:   balanced = 12'd813;    // Sailor Moon           -2.0
        default: balanced = 12'd1024;
        endcase
    end
    always @(posedge clk) gain <= volume ? 12'd1024 : balanced;
endmodule

`default_nettype wire
