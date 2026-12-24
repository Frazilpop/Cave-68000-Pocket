// SPDX-License-Identifier: GPL-3.0-or-later
//
// Cave 68000 for Analogue Pocket: the sine and power tables of a Yamaha FM
// chip, for YM2203.sv (YM2151.sv has the same two in it): the absolute
// sine's first quarter as a 4.8 attenuation, and the power table without its
// implied top bit and low zeros, each word a clock after its address.
//
// The tables (sine, power, phase step, envelope increment, detune) are
// ymfm's, which carries this licence:
//
//   BSD 3-Clause License
//
//   Copyright (c) 2021, Aaron Giles
//   All rights reserved.
//
//   Redistribution and use in source and binary forms, with or without
//   modification, are permitted provided that the following conditions are
//   met:
//
//   1. Redistributions of source code must retain the above copyright
//      notice, this list of conditions and the following disclaimer.
//
//   2. Redistributions in binary form must reproduce the above copyright
//      notice, this list of conditions and the following disclaimer in the
//      documentation and/or other materials provided with the distribution.
//
//   3. Neither the name of the copyright holder nor the names of its
//      contributors may be used to endorse or promote products derived from
//      this software without specific prior written permission.
//
//   THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS
//   IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
//   TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A
//   PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
//   HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
//   SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED
//   TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
//   PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
//   LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
//   NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
//   SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

module CaveFmTables (
  input             clock,
  input       [7:0] sinAddr,
  output reg [11:0] sinQ,
  input       [7:0] powAddr,
  output reg  [9:0] powQ
);
  always @(posedge clock)
    case (sinAddr)
      8'd0: sinQ <= 12'h859; 8'd1: sinQ <= 12'h6c3; 8'd2: sinQ <= 12'h607; 8'd3: sinQ <= 12'h58b;
      8'd4: sinQ <= 12'h52e; 8'd5: sinQ <= 12'h4e4; 8'd6: sinQ <= 12'h4a6; 8'd7: sinQ <= 12'h471;
      8'd8: sinQ <= 12'h443; 8'd9: sinQ <= 12'h41a; 8'd10: sinQ <= 12'h3f5; 8'd11: sinQ <= 12'h3d3;
      8'd12: sinQ <= 12'h3b5; 8'd13: sinQ <= 12'h398; 8'd14: sinQ <= 12'h37e; 8'd15: sinQ <= 12'h365;
      8'd16: sinQ <= 12'h34e; 8'd17: sinQ <= 12'h339; 8'd18: sinQ <= 12'h324; 8'd19: sinQ <= 12'h311;
      8'd20: sinQ <= 12'h2ff; 8'd21: sinQ <= 12'h2ed; 8'd22: sinQ <= 12'h2dc; 8'd23: sinQ <= 12'h2cd;
      8'd24: sinQ <= 12'h2bd; 8'd25: sinQ <= 12'h2af; 8'd26: sinQ <= 12'h2a0; 8'd27: sinQ <= 12'h293;
      8'd28: sinQ <= 12'h286; 8'd29: sinQ <= 12'h279; 8'd30: sinQ <= 12'h26d; 8'd31: sinQ <= 12'h261;
      8'd32: sinQ <= 12'h256; 8'd33: sinQ <= 12'h24b; 8'd34: sinQ <= 12'h240; 8'd35: sinQ <= 12'h236;
      8'd36: sinQ <= 12'h22c; 8'd37: sinQ <= 12'h222; 8'd38: sinQ <= 12'h218; 8'd39: sinQ <= 12'h20f;
      8'd40: sinQ <= 12'h206; 8'd41: sinQ <= 12'h1fd; 8'd42: sinQ <= 12'h1f5; 8'd43: sinQ <= 12'h1ec;
      8'd44: sinQ <= 12'h1e4; 8'd45: sinQ <= 12'h1dc; 8'd46: sinQ <= 12'h1d4; 8'd47: sinQ <= 12'h1cd;
      8'd48: sinQ <= 12'h1c5; 8'd49: sinQ <= 12'h1be; 8'd50: sinQ <= 12'h1b7; 8'd51: sinQ <= 12'h1b0;
      8'd52: sinQ <= 12'h1a9; 8'd53: sinQ <= 12'h1a2; 8'd54: sinQ <= 12'h19b; 8'd55: sinQ <= 12'h195;
      8'd56: sinQ <= 12'h18f; 8'd57: sinQ <= 12'h188; 8'd58: sinQ <= 12'h182; 8'd59: sinQ <= 12'h17c;
      8'd60: sinQ <= 12'h177; 8'd61: sinQ <= 12'h171; 8'd62: sinQ <= 12'h16b; 8'd63: sinQ <= 12'h166;
      8'd64: sinQ <= 12'h160; 8'd65: sinQ <= 12'h15b; 8'd66: sinQ <= 12'h155; 8'd67: sinQ <= 12'h150;
      8'd68: sinQ <= 12'h14b; 8'd69: sinQ <= 12'h146; 8'd70: sinQ <= 12'h141; 8'd71: sinQ <= 12'h13c;
      8'd72: sinQ <= 12'h137; 8'd73: sinQ <= 12'h133; 8'd74: sinQ <= 12'h12e; 8'd75: sinQ <= 12'h129;
      8'd76: sinQ <= 12'h125; 8'd77: sinQ <= 12'h121; 8'd78: sinQ <= 12'h11c; 8'd79: sinQ <= 12'h118;
      8'd80: sinQ <= 12'h114; 8'd81: sinQ <= 12'h10f; 8'd82: sinQ <= 12'h10b; 8'd83: sinQ <= 12'h107;
      8'd84: sinQ <= 12'h103; 8'd85: sinQ <= 12'h0ff; 8'd86: sinQ <= 12'h0fb; 8'd87: sinQ <= 12'h0f8;
      8'd88: sinQ <= 12'h0f4; 8'd89: sinQ <= 12'h0f0; 8'd90: sinQ <= 12'h0ec; 8'd91: sinQ <= 12'h0e9;
      8'd92: sinQ <= 12'h0e5; 8'd93: sinQ <= 12'h0e2; 8'd94: sinQ <= 12'h0de; 8'd95: sinQ <= 12'h0db;
      8'd96: sinQ <= 12'h0d7; 8'd97: sinQ <= 12'h0d4; 8'd98: sinQ <= 12'h0d1; 8'd99: sinQ <= 12'h0cd;
      8'd100: sinQ <= 12'h0ca; 8'd101: sinQ <= 12'h0c7; 8'd102: sinQ <= 12'h0c4; 8'd103: sinQ <= 12'h0c1;
      8'd104: sinQ <= 12'h0be; 8'd105: sinQ <= 12'h0bb; 8'd106: sinQ <= 12'h0b8; 8'd107: sinQ <= 12'h0b5;
      8'd108: sinQ <= 12'h0b2; 8'd109: sinQ <= 12'h0af; 8'd110: sinQ <= 12'h0ac; 8'd111: sinQ <= 12'h0a9;
      8'd112: sinQ <= 12'h0a7; 8'd113: sinQ <= 12'h0a4; 8'd114: sinQ <= 12'h0a1; 8'd115: sinQ <= 12'h09f;
      8'd116: sinQ <= 12'h09c; 8'd117: sinQ <= 12'h099; 8'd118: sinQ <= 12'h097; 8'd119: sinQ <= 12'h094;
      8'd120: sinQ <= 12'h092; 8'd121: sinQ <= 12'h08f; 8'd122: sinQ <= 12'h08d; 8'd123: sinQ <= 12'h08a;
      8'd124: sinQ <= 12'h088; 8'd125: sinQ <= 12'h086; 8'd126: sinQ <= 12'h083; 8'd127: sinQ <= 12'h081;
      8'd128: sinQ <= 12'h07f; 8'd129: sinQ <= 12'h07d; 8'd130: sinQ <= 12'h07a; 8'd131: sinQ <= 12'h078;
      8'd132: sinQ <= 12'h076; 8'd133: sinQ <= 12'h074; 8'd134: sinQ <= 12'h072; 8'd135: sinQ <= 12'h070;
      8'd136: sinQ <= 12'h06e; 8'd137: sinQ <= 12'h06c; 8'd138: sinQ <= 12'h06a; 8'd139: sinQ <= 12'h068;
      8'd140: sinQ <= 12'h066; 8'd141: sinQ <= 12'h064; 8'd142: sinQ <= 12'h062; 8'd143: sinQ <= 12'h060;
      8'd144: sinQ <= 12'h05e; 8'd145: sinQ <= 12'h05c; 8'd146: sinQ <= 12'h05b; 8'd147: sinQ <= 12'h059;
      8'd148: sinQ <= 12'h057; 8'd149: sinQ <= 12'h055; 8'd150: sinQ <= 12'h053; 8'd151: sinQ <= 12'h052;
      8'd152: sinQ <= 12'h050; 8'd153: sinQ <= 12'h04e; 8'd154: sinQ <= 12'h04d; 8'd155: sinQ <= 12'h04b;
      8'd156: sinQ <= 12'h04a; 8'd157: sinQ <= 12'h048; 8'd158: sinQ <= 12'h046; 8'd159: sinQ <= 12'h045;
      8'd160: sinQ <= 12'h043; 8'd161: sinQ <= 12'h042; 8'd162: sinQ <= 12'h040; 8'd163: sinQ <= 12'h03f;
      8'd164: sinQ <= 12'h03e; 8'd165: sinQ <= 12'h03c; 8'd166: sinQ <= 12'h03b; 8'd167: sinQ <= 12'h039;
      8'd168: sinQ <= 12'h038; 8'd169: sinQ <= 12'h037; 8'd170: sinQ <= 12'h035; 8'd171: sinQ <= 12'h034;
      8'd172: sinQ <= 12'h033; 8'd173: sinQ <= 12'h031; 8'd174: sinQ <= 12'h030; 8'd175: sinQ <= 12'h02f;
      8'd176: sinQ <= 12'h02e; 8'd177: sinQ <= 12'h02d; 8'd178: sinQ <= 12'h02b; 8'd179: sinQ <= 12'h02a;
      8'd180: sinQ <= 12'h029; 8'd181: sinQ <= 12'h028; 8'd182: sinQ <= 12'h027; 8'd183: sinQ <= 12'h026;
      8'd184: sinQ <= 12'h025; 8'd185: sinQ <= 12'h024; 8'd186: sinQ <= 12'h023; 8'd187: sinQ <= 12'h022;
      8'd188: sinQ <= 12'h021; 8'd189: sinQ <= 12'h020; 8'd190: sinQ <= 12'h01f; 8'd191: sinQ <= 12'h01e;
      8'd192: sinQ <= 12'h01d; 8'd193: sinQ <= 12'h01c; 8'd194: sinQ <= 12'h01b; 8'd195: sinQ <= 12'h01a;
      8'd196: sinQ <= 12'h019; 8'd197: sinQ <= 12'h018; 8'd198: sinQ <= 12'h017; 8'd199: sinQ <= 12'h017;
      8'd200: sinQ <= 12'h016; 8'd201: sinQ <= 12'h015; 8'd202: sinQ <= 12'h014; 8'd203: sinQ <= 12'h014;
      8'd204: sinQ <= 12'h013; 8'd205: sinQ <= 12'h012; 8'd206: sinQ <= 12'h011; 8'd207: sinQ <= 12'h011;
      8'd208: sinQ <= 12'h010; 8'd209: sinQ <= 12'h00f; 8'd210: sinQ <= 12'h00f; 8'd211: sinQ <= 12'h00e;
      8'd212: sinQ <= 12'h00d; 8'd213: sinQ <= 12'h00d; 8'd214: sinQ <= 12'h00c; 8'd215: sinQ <= 12'h00c;
      8'd216: sinQ <= 12'h00b; 8'd217: sinQ <= 12'h00a; 8'd218: sinQ <= 12'h00a; 8'd219: sinQ <= 12'h009;
      8'd220: sinQ <= 12'h009; 8'd221: sinQ <= 12'h008; 8'd222: sinQ <= 12'h008; 8'd223: sinQ <= 12'h007;
      8'd224: sinQ <= 12'h007; 8'd225: sinQ <= 12'h007; 8'd226: sinQ <= 12'h006; 8'd227: sinQ <= 12'h006;
      8'd228: sinQ <= 12'h005; 8'd229: sinQ <= 12'h005; 8'd230: sinQ <= 12'h005; 8'd231: sinQ <= 12'h004;
      8'd232: sinQ <= 12'h004; 8'd233: sinQ <= 12'h004; 8'd234: sinQ <= 12'h003; 8'd235: sinQ <= 12'h003;
      8'd236: sinQ <= 12'h003; 8'd237: sinQ <= 12'h002; 8'd238: sinQ <= 12'h002; 8'd239: sinQ <= 12'h002;
      8'd240: sinQ <= 12'h002; 8'd241: sinQ <= 12'h001; 8'd242: sinQ <= 12'h001; 8'd243: sinQ <= 12'h001;
      8'd244: sinQ <= 12'h001; 8'd245: sinQ <= 12'h001; 8'd246: sinQ <= 12'h001; 8'd247: sinQ <= 12'h001;
      8'd248: sinQ <= 12'h000; 8'd249: sinQ <= 12'h000; 8'd250: sinQ <= 12'h000; 8'd251: sinQ <= 12'h000;
      8'd252: sinQ <= 12'h000; 8'd253: sinQ <= 12'h000; 8'd254: sinQ <= 12'h000; 8'd255: sinQ <= 12'h000;
    endcase

  always @(posedge clock)
    case (powAddr)
      8'd0: powQ <= 10'h3fa; 8'd1: powQ <= 10'h3f5; 8'd2: powQ <= 10'h3ef; 8'd3: powQ <= 10'h3ea;
      8'd4: powQ <= 10'h3e4; 8'd5: powQ <= 10'h3df; 8'd6: powQ <= 10'h3da; 8'd7: powQ <= 10'h3d4;
      8'd8: powQ <= 10'h3cf; 8'd9: powQ <= 10'h3c9; 8'd10: powQ <= 10'h3c4; 8'd11: powQ <= 10'h3bf;
      8'd12: powQ <= 10'h3b9; 8'd13: powQ <= 10'h3b4; 8'd14: powQ <= 10'h3ae; 8'd15: powQ <= 10'h3a9;
      8'd16: powQ <= 10'h3a4; 8'd17: powQ <= 10'h39f; 8'd18: powQ <= 10'h399; 8'd19: powQ <= 10'h394;
      8'd20: powQ <= 10'h38f; 8'd21: powQ <= 10'h38a; 8'd22: powQ <= 10'h384; 8'd23: powQ <= 10'h37f;
      8'd24: powQ <= 10'h37a; 8'd25: powQ <= 10'h375; 8'd26: powQ <= 10'h370; 8'd27: powQ <= 10'h36a;
      8'd28: powQ <= 10'h365; 8'd29: powQ <= 10'h360; 8'd30: powQ <= 10'h35b; 8'd31: powQ <= 10'h356;
      8'd32: powQ <= 10'h351; 8'd33: powQ <= 10'h34c; 8'd34: powQ <= 10'h347; 8'd35: powQ <= 10'h342;
      8'd36: powQ <= 10'h33d; 8'd37: powQ <= 10'h338; 8'd38: powQ <= 10'h333; 8'd39: powQ <= 10'h32e;
      8'd40: powQ <= 10'h329; 8'd41: powQ <= 10'h324; 8'd42: powQ <= 10'h31f; 8'd43: powQ <= 10'h31a;
      8'd44: powQ <= 10'h315; 8'd45: powQ <= 10'h310; 8'd46: powQ <= 10'h30b; 8'd47: powQ <= 10'h306;
      8'd48: powQ <= 10'h302; 8'd49: powQ <= 10'h2fd; 8'd50: powQ <= 10'h2f8; 8'd51: powQ <= 10'h2f3;
      8'd52: powQ <= 10'h2ee; 8'd53: powQ <= 10'h2e9; 8'd54: powQ <= 10'h2e5; 8'd55: powQ <= 10'h2e0;
      8'd56: powQ <= 10'h2db; 8'd57: powQ <= 10'h2d6; 8'd58: powQ <= 10'h2d2; 8'd59: powQ <= 10'h2cd;
      8'd60: powQ <= 10'h2c8; 8'd61: powQ <= 10'h2c4; 8'd62: powQ <= 10'h2bf; 8'd63: powQ <= 10'h2ba;
      8'd64: powQ <= 10'h2b5; 8'd65: powQ <= 10'h2b1; 8'd66: powQ <= 10'h2ac; 8'd67: powQ <= 10'h2a8;
      8'd68: powQ <= 10'h2a3; 8'd69: powQ <= 10'h29e; 8'd70: powQ <= 10'h29a; 8'd71: powQ <= 10'h295;
      8'd72: powQ <= 10'h291; 8'd73: powQ <= 10'h28c; 8'd74: powQ <= 10'h288; 8'd75: powQ <= 10'h283;
      8'd76: powQ <= 10'h27f; 8'd77: powQ <= 10'h27a; 8'd78: powQ <= 10'h276; 8'd79: powQ <= 10'h271;
      8'd80: powQ <= 10'h26d; 8'd81: powQ <= 10'h268; 8'd82: powQ <= 10'h264; 8'd83: powQ <= 10'h25f;
      8'd84: powQ <= 10'h25b; 8'd85: powQ <= 10'h257; 8'd86: powQ <= 10'h252; 8'd87: powQ <= 10'h24e;
      8'd88: powQ <= 10'h249; 8'd89: powQ <= 10'h245; 8'd90: powQ <= 10'h241; 8'd91: powQ <= 10'h23c;
      8'd92: powQ <= 10'h238; 8'd93: powQ <= 10'h234; 8'd94: powQ <= 10'h230; 8'd95: powQ <= 10'h22b;
      8'd96: powQ <= 10'h227; 8'd97: powQ <= 10'h223; 8'd98: powQ <= 10'h21e; 8'd99: powQ <= 10'h21a;
      8'd100: powQ <= 10'h216; 8'd101: powQ <= 10'h212; 8'd102: powQ <= 10'h20e; 8'd103: powQ <= 10'h209;
      8'd104: powQ <= 10'h205; 8'd105: powQ <= 10'h201; 8'd106: powQ <= 10'h1fd; 8'd107: powQ <= 10'h1f9;
      8'd108: powQ <= 10'h1f5; 8'd109: powQ <= 10'h1f0; 8'd110: powQ <= 10'h1ec; 8'd111: powQ <= 10'h1e8;
      8'd112: powQ <= 10'h1e4; 8'd113: powQ <= 10'h1e0; 8'd114: powQ <= 10'h1dc; 8'd115: powQ <= 10'h1d8;
      8'd116: powQ <= 10'h1d4; 8'd117: powQ <= 10'h1d0; 8'd118: powQ <= 10'h1cc; 8'd119: powQ <= 10'h1c8;
      8'd120: powQ <= 10'h1c4; 8'd121: powQ <= 10'h1c0; 8'd122: powQ <= 10'h1bc; 8'd123: powQ <= 10'h1b8;
      8'd124: powQ <= 10'h1b4; 8'd125: powQ <= 10'h1b0; 8'd126: powQ <= 10'h1ac; 8'd127: powQ <= 10'h1a8;
      8'd128: powQ <= 10'h1a4; 8'd129: powQ <= 10'h1a0; 8'd130: powQ <= 10'h19c; 8'd131: powQ <= 10'h199;
      8'd132: powQ <= 10'h195; 8'd133: powQ <= 10'h191; 8'd134: powQ <= 10'h18d; 8'd135: powQ <= 10'h189;
      8'd136: powQ <= 10'h185; 8'd137: powQ <= 10'h181; 8'd138: powQ <= 10'h17e; 8'd139: powQ <= 10'h17a;
      8'd140: powQ <= 10'h176; 8'd141: powQ <= 10'h172; 8'd142: powQ <= 10'h16f; 8'd143: powQ <= 10'h16b;
      8'd144: powQ <= 10'h167; 8'd145: powQ <= 10'h163; 8'd146: powQ <= 10'h160; 8'd147: powQ <= 10'h15c;
      8'd148: powQ <= 10'h158; 8'd149: powQ <= 10'h154; 8'd150: powQ <= 10'h151; 8'd151: powQ <= 10'h14d;
      8'd152: powQ <= 10'h149; 8'd153: powQ <= 10'h146; 8'd154: powQ <= 10'h142; 8'd155: powQ <= 10'h13e;
      8'd156: powQ <= 10'h13b; 8'd157: powQ <= 10'h137; 8'd158: powQ <= 10'h134; 8'd159: powQ <= 10'h130;
      8'd160: powQ <= 10'h12c; 8'd161: powQ <= 10'h129; 8'd162: powQ <= 10'h125; 8'd163: powQ <= 10'h122;
      8'd164: powQ <= 10'h11e; 8'd165: powQ <= 10'h11b; 8'd166: powQ <= 10'h117; 8'd167: powQ <= 10'h114;
      8'd168: powQ <= 10'h110; 8'd169: powQ <= 10'h10c; 8'd170: powQ <= 10'h109; 8'd171: powQ <= 10'h106;
      8'd172: powQ <= 10'h102; 8'd173: powQ <= 10'h0ff; 8'd174: powQ <= 10'h0fb; 8'd175: powQ <= 10'h0f8;
      8'd176: powQ <= 10'h0f4; 8'd177: powQ <= 10'h0f1; 8'd178: powQ <= 10'h0ed; 8'd179: powQ <= 10'h0ea;
      8'd180: powQ <= 10'h0e7; 8'd181: powQ <= 10'h0e3; 8'd182: powQ <= 10'h0e0; 8'd183: powQ <= 10'h0dc;
      8'd184: powQ <= 10'h0d9; 8'd185: powQ <= 10'h0d6; 8'd186: powQ <= 10'h0d2; 8'd187: powQ <= 10'h0cf;
      8'd188: powQ <= 10'h0cc; 8'd189: powQ <= 10'h0c8; 8'd190: powQ <= 10'h0c5; 8'd191: powQ <= 10'h0c2;
      8'd192: powQ <= 10'h0be; 8'd193: powQ <= 10'h0bb; 8'd194: powQ <= 10'h0b8; 8'd195: powQ <= 10'h0b5;
      8'd196: powQ <= 10'h0b1; 8'd197: powQ <= 10'h0ae; 8'd198: powQ <= 10'h0ab; 8'd199: powQ <= 10'h0a8;
      8'd200: powQ <= 10'h0a4; 8'd201: powQ <= 10'h0a1; 8'd202: powQ <= 10'h09e; 8'd203: powQ <= 10'h09b;
      8'd204: powQ <= 10'h098; 8'd205: powQ <= 10'h094; 8'd206: powQ <= 10'h091; 8'd207: powQ <= 10'h08e;
      8'd208: powQ <= 10'h08b; 8'd209: powQ <= 10'h088; 8'd210: powQ <= 10'h085; 8'd211: powQ <= 10'h082;
      8'd212: powQ <= 10'h07e; 8'd213: powQ <= 10'h07b; 8'd214: powQ <= 10'h078; 8'd215: powQ <= 10'h075;
      8'd216: powQ <= 10'h072; 8'd217: powQ <= 10'h06f; 8'd218: powQ <= 10'h06c; 8'd219: powQ <= 10'h069;
      8'd220: powQ <= 10'h066; 8'd221: powQ <= 10'h063; 8'd222: powQ <= 10'h060; 8'd223: powQ <= 10'h05d;
      8'd224: powQ <= 10'h05a; 8'd225: powQ <= 10'h057; 8'd226: powQ <= 10'h054; 8'd227: powQ <= 10'h051;
      8'd228: powQ <= 10'h04e; 8'd229: powQ <= 10'h04b; 8'd230: powQ <= 10'h048; 8'd231: powQ <= 10'h045;
      8'd232: powQ <= 10'h042; 8'd233: powQ <= 10'h03f; 8'd234: powQ <= 10'h03c; 8'd235: powQ <= 10'h039;
      8'd236: powQ <= 10'h036; 8'd237: powQ <= 10'h033; 8'd238: powQ <= 10'h030; 8'd239: powQ <= 10'h02d;
      8'd240: powQ <= 10'h02a; 8'd241: powQ <= 10'h028; 8'd242: powQ <= 10'h025; 8'd243: powQ <= 10'h022;
      8'd244: powQ <= 10'h01f; 8'd245: powQ <= 10'h01c; 8'd246: powQ <= 10'h019; 8'd247: powQ <= 10'h016;
      8'd248: powQ <= 10'h014; 8'd249: powQ <= 10'h011; 8'd250: powQ <= 10'h00e; 8'd251: powQ <= 10'h00b;
      8'd252: powQ <= 10'h008; 8'd253: powQ <= 10'h006; 8'd254: powQ <= 10'h003; 8'd255: powQ <= 10'h000;
    endcase
endmodule
