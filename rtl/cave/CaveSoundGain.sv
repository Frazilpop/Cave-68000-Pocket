// SPDX-License-Identifier: GPL-3.0-or-later
// Cave 68000 for Analogue Pocket — the speaker's gain and its clamp.
//
// The sum a board's mix makes (MAME's speaker, before its 16-bit clamp)
// times a gain, then clamped to 16 bits. The gain is unsigned, 1024 = 1.0
// (two whole bits, ten fraction bits): at 1024 the product shifted back is
// the sum itself, so the output is exactly the clamp the mix had without it
// (MAME's levels). Above 1.0 a quiet game is brought up; below it a loud one
// comes down, and since the gain is taken before the clamp it loses its
// clipping too. Fractions are taken towards minus infinity.
//
// The sum is first held to 18 bits: with the gain at least 256 (0.25) any sum
// beyond that clamps either way, so the product fits one 18 x 18 multiplier.
// Combinational; the mixes register what comes out.
module CaveSoundGain #(
  parameter integer W = 22              // the sum's width
) (
  input  wire signed [W-1:0] x,
  input  wire        [11:0]  gain,      // 1024 = 1.0; at least 256
  output wire        [15:0]  y
);
  wire signed [17:0] xs = (x > $signed(W'(131071)))  ? 18'sh1ffff :
                          (x < -$signed(W'(131072))) ? 18'sh20000 : x[17:0];
  wire signed [30:0] p  = xs * $signed({1'b0, gain});
  wire signed [20:0] s  = p[30:10];
  assign y = (s > 21'sd32767) ? 16'h7fff : (s < -21'sd32768) ? 16'h8000 : s[15:0];
endmodule
