// T164 WP2 (the host, all cores): the HDMI mode timing generator, from the A1200's (T107 D7). One of the 13 modes of this copy's hdmi_modes_amiga.vh
// (tools/hdmi_modes.py amiga-gen: the host's rows 0..2 and 6..11, T316's row 5 (1280 x 1024 at 50 Hz), plus T188's Amiga rows 12..14 that run while
// Frame follow is On, T234) is taken while rst is high and kept; the generator then runs free. A mode that is not in the table (hm_valid 0: rows 3, 4
// and 15) is refused: `valid` is 0 and the generator never starts (`running` stays 0).
//
// `align` (T164 G5, Q4): a one-clock pulse from the VIC path; only on a locked row (hm_locked: the two 1080p rows) it restarts the frame at
// the origin of the active area (the pixel after the one registered at the pulse clock is cx = xact0, cy = yact0), as vic_scaler's `frame_seen && !locked` did with its own counters.
// On every other row it is ignored. `aligned` is set by the first accepted pulse and cleared by rst.
//
// Pixel repetition ("gear" g, 1/2/3/5): clk is the TMDS clock, g x the pixel clock; every video pixel lasts g clocks. `ce` is high in
// the last clock of a pixel; every register of the pixel chain after this module (overlay, pix_layer) changes only when ce is high,
// so each pixel value is held for g clocks and the encoder (hdmi.v fork, clocked every cycle) sends it g times.
//
// Counters, as the pixel chain takes them (cx, cy): cx = 0 at the first clock after the active area, then front porch, sync, back porch
// (blanking B = hfp + hsync + hbp), the active area is cx B .. B + hact - 1; cy = 0 at the first line after the active lines, vertical
// front porch, sync, back porch (Bv), active lines Bv .. Bv + vact - 1. xact0 = B and yact0 = Bv go down to the layers as their origin
// (they replaced the 768 / 45 of vic_scaler's fixed 1080p). hs/vs have the mode's polarity. vs changes only at the pixel where hs starts (T390 D1, CTA-861): from line vs0 to
// line vs1, there. rgb is black.
//
// For the encoder: sx_e = g * B (first active TMDS clock of the line), fw_m1 = g * htot - 1, sy = Bv, ey = Bv + vact = vtot, and the
// phase ph_e: clocks since the pixel registers last changed, so that g * cx + ph_e is the position in TMDS clocks.
// T370 (FOLLOW = 1, `fol` taken with the mode): the frame follows the core with a constant geometry. The pixel clock and the number of lines stay the row's;
// the length of the line is the core's frame divided by the lines, and the remainder makes the first r lines of every frame one pixel longer. The pixels are added at
// cx = 1 of the front porch (cx stands there). A followed row has its sync pulse at cx = HS_AT, where the preamble of the encoder's data island begins (hdmi.v: preamble 4 .. 11, guard 12, 13,
// packets from 14): the level is one and the same from the preamble to the guard. Its front porch is never shorter than HFP_MIN pixels: at least HFP_MIN - HS_AT are always added.
// A line with a shorter front porch, or longer than 17/16 of the row's: the row as it is in the table. No core event (menu, reset): the last geometry stays. The first rate known, or one that
// is more than 1/32 away (50 / 60 Hz), gives one long frame that takes the phase at once. A smaller change, and every correction of the phase, is a glide: from one frame to the next the frame
// grows or shrinks by at most 1/8 pixel a line, so no line by more than one pixel, and there is no long frame. Core frames that differ from the one before by more than 1/64 are not measured.
// All of it is computed by a small processor, one adder and 32 registers in distributed RAM (a word of its program every three clocks, thousands fit in a frame). The program and
// what it computes are in tools/follow_rom.py.
module hdmi_timing #(
    parameter FOLLOW = 0
) (
    input  wire        clk,
    input  wire        rst,             // sync to clk; mode is taken while it is high
    input  wire [3:0]  mode,            // family * 6 + hdmi (hdmi_modes_amiga.vh)
    input  wire        align,           // pulse (clk): re-phase the frame on a locked row
    output wire        valid,           // the captured mode is a row of the table
    output reg         aligned,         // an align pulse was accepted since rst
    output reg         ce,
    output reg  [23:0] rgb,
    output reg         de, hs, vs,
    output reg  [11:0] cx,
    output reg  [10:0] cy,
    output reg         running,
    // the mode, static while running
    output reg  [11:0] hact,
    output reg  [10:0] vact,
    output reg  [11:0] xact0,
    output reg  [10:0] yact0,
    output reg  [3:0]  gear,
    output reg  [6:0]  vic,
    output reg  [31:0] rate,            // the PIXEL clock in Hz (hm_rate); the TMDS clock is gear times it
    output reg  [12:0] sx_e,
    output reg  [12:0] fw_m1,
    output reg  [10:0] sy_e,
    output reg  [10:0] ey_e,
    output reg  [2:0]  ph_e,
    output wire [3:0]  mode_q,          // the mode this generator runs (JTAG read-out)
    input  wire        core_tgl,        // toggle, one per complete core frame or field (any clock domain; crossed here). Unused with FOLLOW = 0
    input  wire        fol,             // clk, static while running: follow the core (taken while rst is high)
    output wire [23:0] fol_st           // {long frames made (8), 0, no core event, rate known, line length in use (else the table's), line length (12)}
);
`include "hdmi_modes_amiga.vh"   // T234: a name of its own - Vivado runs in host/, where host/hdmi_modes.vh (no rows 12..14) would be found first

    localparam [11:0] HS_AT = 12'd4;                // cx of a followed row's sync pulse (the program knows it too)

    // ---- the mode: captured while rst (rst is held for several clocks, running waits for what follows from it). Everything that follows from the row is a constant of {followed, m}: one
    // table of 32 entries per bit, no adders
    reg  [3:0]   m = 4'd2;
    reg          fo = 1'b0;
    assign mode_q = m;
    assign valid = hm_valid(m);
    wire do_align = align && hm_locked(m);
    reg          hpol, vpol;
    reg  [11:0]  hs0_m1, hs1_m1, xact0_m1, htot_m1;  // the sync pulse: hs0 .. hs1 - 1
    reg  [10:0]  vs0_m1, vs1_m1, yact0_m1, vtot_m1;
    reg  [6:0]   r_vic;
    localparam KW = 151;
    function [KW-1:0] row_k(input [3:0] i, input f);
        reg [104:0] r; reg [11:0] h0, x0, ht; reg [10:0] y0, vt; reg [12:0] g;
        begin
            r = hm_row(i);
            h0 = f ? HS_AT : r[81:70];
            x0 = h0 + r[69:58] + r[57:46]; ht = x0 + r[93:82];
            y0 = r[33:23] + r[22:12] + r[11:1]; vt = y0 + r[44:34];
            g = {9'd0, r[97:94]};
            row_k = {r[104:98], r[97:94], r[93:82], r[44:34], r[45], r[0],
                     h0 - 12'd1, h0 + r[69:58] - 12'd1, x0 - 12'd1, ht - 12'd1, x0, r[33:23] - 11'd1, r[33:23] + r[22:12] - 11'd1, y0 - 11'd1, vt - 11'd1, y0};
        end
    endfunction
    function [25:0] row_e(input [3:0] i, input f);   // the encoder's positions in TMDS clocks, and what vtot is
        reg [104:0] r; reg [12:0] x0, ht, g;
        begin
            r = hm_row(i);
            x0 = (f ? HS_AT : r[81:70]) + r[69:58] + r[57:46]; ht = x0 + r[93:82]; g = {9'd0, r[97:94]};
            x0 = x0 * g; ht = ht * g - 13'd1;
            row_e = {x0, ht};
        end
    endfunction
    wire [KW-1:0] kn;
    wire [25:0]   ke;
    genvar gi, gb;
    generate
        for (gb = 0; gb < KW; gb = gb + 1) begin : kbit
            wire [31:0] c;
            for (gi = 0; gi < 32; gi = gi + 1) begin : ent
                localparam [KW-1:0] K = row_k(gi % 16, (gi >= 16) && (FOLLOW != 0));
                assign c[gi] = K[gb];
            end
            assign kn[gb] = c[{fo, m}];
        end
        for (gb = 0; gb < 26; gb = gb + 1) begin : ebit
            wire [31:0] c;
            for (gi = 0; gi < 32; gi = gi + 1) begin : ent
                localparam [25:0] K = row_e(gi % 16, (gi >= 16) && (FOLLOW != 0));
                assign c[gi] = K[gb];
            end
            assign ke[gb] = c[{fo, m}];
        end
    endgenerate
    reg          r60 = 1'b0;                         // the followed line is that short: a 50 Hz television row runs near 60 Hz
    always @(posedge clk) begin
        if (rst) begin m <= mode; fo <= fol && (FOLLOW != 0); end
        {r_vic, gear, hact, vact, hpol, vpol, hs0_m1, hs1_m1, xact0_m1, htot_m1, xact0, vs0_m1, vs1_m1, yact0_m1, vtot_m1, yact0} <= kn;
        {sx_e, fw_m1} <= ke;
        rate <= hm_rate(m);
        vic <= r60 && m == 4'd13 ? 7'd4 : r60 && m == 4'd14 ? 7'd16 : r_vic;          // the 60 Hz code of the same resolution
        sy_e <= yact0;
        ey_e <= vtot_m1 + 11'd1;
    end

    // ---- T370: the processor (see the header and tools/follow_rom.py)
    reg  [11:0] ext_f = 12'd0;               // pixels added to every line
    reg  [11:0] rm1 = 12'hFFF;               // the last line with one pixel more; negative: none
    reg         pad = 1'b0, hit = 1'b0;      // the long frame: the first line of the back porch repeats until the core's phase is there
    reg         in_f = 1'b0, ini = 1'b0, cm = 1'b0, dead = 1'b1, known = 1'b0;
    reg  [7:0]  njmp = 8'd0;
    reg  [11:0] h_len = 12'd0;
    assign fol_st = {njmp, 1'b0, dead, known, in_f, h_len};
    reg         fs = 1'b0;                   // a frame has started
    reg         bp1 = 1'b0;                  // the line is the first of the back porch
    reg         pad_done = 1'b0;             // it has been left
    reg         vlast = 1'b0;                // the line is the frame's last
    (* ASYNC_REG = "TRUE" *) reg [2:0] cs = 3'd0;
    always @(posedge clk) cs <= {cs[1:0], core_tgl};
    (* use_dsp = "yes" *) reg [27:0] now = 28'd0;    // pixels, as wide as the accumulator: differences are right over its wrap
    always @(posedge clk) if (ce) now <= now + 28'd1;
    reg  [27:0] snap = 28'd0;                // now, or that of the core event that waits
    reg         ev = 1'b0, fsp = 1'b0;
    reg  [1:0]  ph3 = 2'd0;                  // 0 the word is read, 1 the register, 2 it is carried out
    reg  [8:0]  pc = 9'd0;
    (* rom_style = "block" *) reg [17:0] w = 18'd0;
    (* ram_style = "distributed" *) reg [27:0] rf [0:31];
    reg  [27:0] acc = 28'd0, mq = 28'd0;
    wire        ex2 = ph3 == 2'd2;
    wire [2:0]  op = w[11:9];
    wire        neg = acc[27];
    reg  [27:0] wd;
    always @* case (w[17] ? 2'd3 : w[1:0])
        2'd0:    wd = acc;
        2'd1:    wd = snap;
        2'd2:    wd = {acc[27], acc[27:1]};
        default: wd = {16'd0, w[11:0]};
    endcase
    reg         cond;
    always @* case (w[14:12])
        3'd0:    cond = 1'b1;
        3'd1:    cond = neg;
        3'd2:    cond = !neg;
        3'd3:    cond = ev;
        3'd4:    cond = fsp;
        3'd5:    cond = pad && bp1 && !hit;
        3'd6:    cond = cm && vlast;
        default: cond = !fo;
    endcase
    wire        out = ex2 && !w[17] && op == 3'd4;
    wire        sub = op == 3'd2;
    // ---- follow_rom: made by tools/follow_rom.py build from the program there (404 words, 32 registers) - do not edit
    always @(posedge clk) case (pc)
    9'd0: w <= 18'h23001; 9'd1: w <= 18'h24002; 9'd2: w <= 18'h25000; 9'd3: w <= 18'h05000; 9'd4: w <= 18'h03400; 9'd5: w <= 18'h06600;
    9'd6: w <= 18'h07600; 9'd7: w <= 18'h08600; 9'd8: w <= 18'h09600; 9'd9: w <= 18'h0A600; 9'd10: w <= 18'h00804; 9'd11: w <= 18'h0080C;
    9'd12: w <= 18'h05000; 9'd13: w <= 18'h00805; 9'd14: w <= 18'h00806; 9'd15: w <= 18'h0080B; 9'd16: w <= 18'h00809; 9'd17: w <= 18'h0B600;
    9'd18: w <= 18'h0C600; 9'd19: w <= 18'h2D003; 9'd20: w <= 18'h00000; 9'd21: w <= 18'h0E600; 9'd22: w <= 18'h0E200; 9'd23: w <= 18'h0E600;
    9'd24: w <= 18'h0E200; 9'd25: w <= 18'h0E600; 9'd26: w <= 18'h0E200; 9'd27: w <= 18'h0E600; 9'd28: w <= 18'h0E200; 9'd29: w <= 18'h0E600;
    9'd30: w <= 18'h0E200; 9'd31: w <= 18'h0E600; 9'd32: w <= 18'h0E200; 9'd33: w <= 18'h0F600; 9'd34: w <= 18'h01000; 9'd35: w <= 18'h00802;
    9'd36: w <= 18'h07A2D; 9'd37: w <= 18'h02400; 9'd38: w <= 18'h00803; 9'd39: w <= 18'h00807; 9'd40: w <= 18'h03A2E; 9'd41: w <= 18'h04AB5;
    9'd42: w <= 18'h06B67; 9'd43: w <= 18'h05B89; 9'd44: w <= 18'h00A28; 9'd45: w <= 18'h00A2D; 9'd46: w <= 18'h10601; 9'd47: w <= 18'h00800;
    9'd48: w <= 18'h05000; 9'd49: w <= 18'h0D600; 9'd50: w <= 18'h0080C; 9'd51: w <= 18'h10000; 9'd52: w <= 18'h11400; 9'd53: w <= 18'h12600;
    9'd54: w <= 18'h10000; 9'd55: w <= 18'h11600; 9'd56: w <= 18'h12000; 9'd57: w <= 18'h0C400; 9'd58: w <= 18'h13600; 9'd59: w <= 18'h02A3E;
    9'd60: w <= 18'h05000; 9'd61: w <= 18'h13400; 9'd62: w <= 18'h13600; 9'd63: w <= 18'h12000; 9'd64: w <= 18'h0C600; 9'd65: w <= 18'h0E602;
    9'd66: w <= 18'h0E000; 9'd67: w <= 18'h0E602; 9'd68: w <= 18'h0E000; 9'd69: w <= 18'h0E602; 9'd70: w <= 18'h0E000; 9'd71: w <= 18'h0E602;
    9'd72: w <= 18'h0E000; 9'd73: w <= 18'h0E602; 9'd74: w <= 18'h0E000; 9'd75: w <= 18'h0E602; 9'd76: w <= 18'h0E000; 9'd77: w <= 18'h13400;
    9'd78: w <= 18'h01AB0; 9'd79: w <= 18'h2E010; 9'd80: w <= 18'h14000; 9'd81: w <= 18'h03200; 9'd82: w <= 18'h14600; 9'd83: w <= 18'h0E400;
    9'd84: w <= 18'h01A28; 9'd85: w <= 18'h10000; 9'd86: w <= 18'h15400; 9'd87: w <= 18'h0E602; 9'd88: w <= 18'h0E000; 9'd89: w <= 18'h0E602;
    9'd90: w <= 18'h0E000; 9'd91: w <= 18'h0E602; 9'd92: w <= 18'h0E000; 9'd93: w <= 18'h0E602; 9'd94: w <= 18'h0E000; 9'd95: w <= 18'h12600;
    9'd96: w <= 18'h10000; 9'd97: w <= 18'h15600; 9'd98: w <= 18'h05000; 9'd99: w <= 18'h14600; 9'd100: w <= 18'h07000; 9'd101: w <= 18'h01AA8;
    9'd102: w <= 18'h12000; 9'd103: w <= 18'h07400; 9'd104: w <= 18'h13600; 9'd105: w <= 18'h02A6C; 9'd106: w <= 18'h05000; 9'd107: w <= 18'h13400;
    9'd108: w <= 18'h00400; 9'd109: w <= 18'h03400; 9'd110: w <= 18'h02A7B; 9'd111: w <= 18'h13000; 9'd112: w <= 18'h0E602; 9'd113: w <= 18'h0E000;
    9'd114: w <= 18'h0E602; 9'd115: w <= 18'h0E000; 9'd116: w <= 18'h0E602; 9'd117: w <= 18'h0E000; 9'd118: w <= 18'h07200; 9'd119: w <= 18'h07600;
    9'd120: w <= 18'h06000; 9'd121: w <= 18'h08600; 9'd122: w <= 18'h00A28; 9'd123: w <= 18'h12000; 9'd124: w <= 18'h08400; 9'd125: w <= 18'h13600;
    9'd126: w <= 18'h02A81; 9'd127: w <= 18'h05000; 9'd128: w <= 18'h13400; 9'd129: w <= 18'h00400; 9'd130: w <= 18'h03400; 9'd131: w <= 18'h01A89;
    9'd132: w <= 18'h12000; 9'd133: w <= 18'h08600; 9'd134: w <= 18'h05000; 9'd135: w <= 18'h16600; 9'd136: w <= 18'h00A28; 9'd137: w <= 18'h16000;
    9'd138: w <= 18'h03200; 9'd139: w <= 18'h16600; 9'd140: w <= 18'h12000; 9'd141: w <= 18'h07400; 9'd142: w <= 18'h13600; 9'd143: w <= 18'h02A92;
    9'd144: w <= 18'h05000; 9'd145: w <= 18'h13400; 9'd146: w <= 18'h13600; 9'd147: w <= 18'h07000; 9'd148: w <= 18'h0E602; 9'd149: w <= 18'h0E000;
    9'd150: w <= 18'h0E602; 9'd151: w <= 18'h0E000; 9'd152: w <= 18'h0E602; 9'd153: w <= 18'h0E000; 9'd154: w <= 18'h0E602; 9'd155: w <= 18'h0E000;
    9'd156: w <= 18'h0E602; 9'd157: w <= 18'h0E000; 9'd158: w <= 18'h13400; 9'd159: w <= 18'h01AA2; 9'd160: w <= 18'h03000; 9'd161: w <= 18'h00AAA;
    9'd162: w <= 18'h16000; 9'd163: w <= 18'h04400; 9'd164: w <= 18'h03400; 9'd165: w <= 18'h01A28; 9'd166: w <= 18'h04000; 9'd167: w <= 18'h00AAA;
    9'd168: w <= 18'h04000; 9'd169: w <= 18'h0080D; 9'd170: w <= 18'h09600; 9'd171: w <= 18'h12000; 9'd172: w <= 18'h07600; 9'd173: w <= 18'h06000;
    9'd174: w <= 18'h08600; 9'd175: w <= 18'h00A28; 9'd176: w <= 18'h10000; 9'd177: w <= 18'h15600; 9'd178: w <= 18'h05000; 9'd179: w <= 18'h14600;
    9'd180: w <= 18'h00A28; 9'd181: w <= 18'h13601; 9'd182: w <= 18'h00801; 9'd183: w <= 18'h0D000; 9'd184: w <= 18'h03200; 9'd185: w <= 18'h0D600;
    9'd186: w <= 18'h04000; 9'd187: w <= 18'h0D400; 9'd188: w <= 18'h0080C; 9'd189: w <= 18'h0D000; 9'd190: w <= 18'h04400; 9'd191: w <= 18'h02A28;
    9'd192: w <= 18'h07000; 9'd193: w <= 18'h01A28; 9'd194: w <= 18'h06000; 9'd195: w <= 18'h17600; 9'd196: w <= 18'h0A000; 9'd197: w <= 18'h03200;
    9'd198: w <= 18'h0A600; 9'd199: w <= 18'h02ACA; 9'd200: w <= 18'h09000; 9'd201: w <= 18'h01B1E; 9'd202: w <= 18'h2E010; 9'd203: w <= 18'h05000;
    9'd204: w <= 18'h0E400; 9'd205: w <= 18'h0A600; 9'd206: w <= 18'h07000; 9'd207: w <= 18'h18602; 9'd208: w <= 18'h18000; 9'd209: w <= 18'h0E602;
    9'd210: w <= 18'h0E000; 9'd211: w <= 18'h12602; 9'd212: w <= 18'h12000; 9'd213: w <= 18'h0E602; 9'd214: w <= 18'h0E000; 9'd215: w <= 18'h0E602;
    9'd216: w <= 18'h0E000; 9'd217: w <= 18'h12200; 9'd218: w <= 18'h18200; 9'd219: w <= 18'h19600; 9'd220: w <= 18'h13000; 9'd221: w <= 18'h10400;
    9'd222: w <= 18'h19400; 9'd223: w <= 18'h13600; 9'd224: w <= 18'h18200; 9'd225: w <= 18'h02AE5; 9'd226: w <= 18'h13000; 9'd227: w <= 18'h07200;
    9'd228: w <= 18'h13600; 9'd229: w <= 18'h13000; 9'd230: w <= 18'h0E602; 9'd231: w <= 18'h0E000; 9'd232: w <= 18'h0E602; 9'd233: w <= 18'h0E000;
    9'd234: w <= 18'h0E602; 9'd235: w <= 18'h0E000; 9'd236: w <= 18'h0E602; 9'd237: w <= 18'h0E000; 9'd238: w <= 18'h0E602; 9'd239: w <= 18'h0E000;
    9'd240: w <= 18'h0E602; 9'd241: w <= 18'h0E000; 9'd242: w <= 18'h0E602; 9'd243: w <= 18'h0E000; 9'd244: w <= 18'h13602; 9'd245: w <= 18'h13000;
    9'd246: w <= 18'h00000; 9'd247: w <= 18'h00200; 9'd248: w <= 18'h18600; 9'd249: w <= 18'h13400; 9'd250: w <= 18'h02AFD; 9'd251: w <= 18'h18000;
    9'd252: w <= 18'h13600; 9'd253: w <= 18'h13000; 9'd254: w <= 18'h18200; 9'd255: w <= 18'h02B03; 9'd256: w <= 18'h05000; 9'd257: w <= 18'h18400;
    9'd258: w <= 18'h13600; 9'd259: w <= 18'h07000; 9'd260: w <= 18'h13400; 9'd261: w <= 18'h1A600; 9'd262: w <= 18'h09000; 9'd263: w <= 18'h04400;
    9'd264: w <= 18'h01B1E; 9'd265: w <= 18'h05000; 9'd266: w <= 18'h17600; 9'd267: w <= 18'h1A000; 9'd268: w <= 18'h1B600; 9'd269: w <= 18'h07000;
    9'd270: w <= 18'h0E602; 9'd271: w <= 18'h0E000; 9'd272: w <= 18'h0E602; 9'd273: w <= 18'h0E000; 9'd274: w <= 18'h0E602; 9'd275: w <= 18'h0E000;
    9'd276: w <= 18'h0E602; 9'd277: w <= 18'h0E000; 9'd278: w <= 18'h0E602; 9'd279: w <= 18'h0E000; 9'd280: w <= 18'h1C602; 9'd281: w <= 18'h1C000;
    9'd282: w <= 18'h0E602; 9'd283: w <= 18'h0E000; 9'd284: w <= 18'h19200; 9'd285: w <= 18'h1D600; 9'd286: w <= 18'h00000; 9'd287: w <= 18'h0E602;
    9'd288: w <= 18'h0E000; 9'd289: w <= 18'h0E602; 9'd290: w <= 18'h0E000; 9'd291: w <= 18'h0E602; 9'd292: w <= 18'h0E000; 9'd293: w <= 18'h1A000;
    9'd294: w <= 18'h1B400; 9'd295: w <= 18'h01B2D; 9'd296: w <= 18'h0E400; 9'd297: w <= 18'h01B32; 9'd298: w <= 18'h1B000; 9'd299: w <= 18'h0E200;
    9'd300: w <= 18'h00B33; 9'd301: w <= 18'h0E200; 9'd302: w <= 18'h02B32; 9'd303: w <= 18'h1B000; 9'd304: w <= 18'h0E400; 9'd305: w <= 18'h00B33;
    9'd306: w <= 18'h1A000; 9'd307: w <= 18'h1B600; 9'd308: w <= 18'h18600; 9'd309: w <= 18'h05000; 9'd310: w <= 18'h1E600; 9'd311: w <= 18'h18000;
    9'd312: w <= 18'h0F400; 9'd313: w <= 18'h01B40; 9'd314: w <= 18'h18600; 9'd315: w <= 18'h2E040; 9'd316: w <= 18'h1E000; 9'd317: w <= 18'h0E200;
    9'd318: w <= 18'h1E600; 9'd319: w <= 18'h00B37; 9'd320: w <= 18'h18000; 9'd321: w <= 18'h00400; 9'd322: w <= 18'h01B48; 9'd323: w <= 18'h18600;
    9'd324: w <= 18'h1E000; 9'd325: w <= 18'h03200; 9'd326: w <= 18'h1E600; 9'd327: w <= 18'h00B40; 9'd328: w <= 18'h2E004; 9'd329: w <= 18'h1E000;
    9'd330: w <= 18'h02400; 9'd331: w <= 18'h0E400; 9'd332: w <= 18'h01B5F; 9'd333: w <= 18'h01000; 9'd334: w <= 18'h0E602; 9'd335: w <= 18'h0E000;
    9'd336: w <= 18'h0E602; 9'd337: w <= 18'h0E000; 9'd338: w <= 18'h0E602; 9'd339: w <= 18'h0E000; 9'd340: w <= 18'h0E602; 9'd341: w <= 18'h0E000;
    9'd342: w <= 18'h01200; 9'd343: w <= 18'h1E400; 9'd344: w <= 18'h01B5F; 9'd345: w <= 18'h06000; 9'd346: w <= 18'h1F600; 9'd347: w <= 18'h06000;
    9'd348: w <= 18'h09600; 9'd349: w <= 18'h0080B; 9'd350: w <= 18'h00A28; 9'd351: w <= 18'h01000; 9'd352: w <= 18'h1E600; 9'd353: w <= 18'h05000;
    9'd354: w <= 18'h18600; 9'd355: w <= 18'h1F600; 9'd356: w <= 18'h06000; 9'd357: w <= 18'h17600; 9'd358: w <= 18'h00B5B; 9'd359: w <= 18'h05000;
    9'd360: w <= 18'h0080B; 9'd361: w <= 18'h1E000; 9'd362: w <= 18'h00802; 9'd363: w <= 18'h02400; 9'd364: w <= 18'h00803; 9'd365: w <= 18'h18000;
    9'd366: w <= 18'h03400; 9'd367: w <= 18'h00804; 9'd368: w <= 18'h1F000; 9'd369: w <= 18'h00805; 9'd370: w <= 18'h01000; 9'd371: w <= 18'h0E602;
    9'd372: w <= 18'h0E000; 9'd373: w <= 18'h0E602; 9'd374: w <= 18'h0E000; 9'd375: w <= 18'h0E602; 9'd376: w <= 18'h0E000; 9'd377: w <= 18'h12602;
    9'd378: w <= 18'h12000; 9'd379: w <= 18'h0E602; 9'd380: w <= 18'h0E000; 9'd381: w <= 18'h12200; 9'd382: w <= 18'h1E200; 9'd383: w <= 18'h01400;
    9'd384: w <= 18'h00806; 9'd385: w <= 18'h17000; 9'd386: w <= 18'h01A28; 9'd387: w <= 18'h00808; 9'd388: w <= 18'h0B000; 9'd389: w <= 18'h03200;
    9'd390: w <= 18'h0B600; 9'd391: w <= 18'h00809; 9'd392: w <= 18'h00A28; 9'd393: w <= 18'h0E601; 9'd394: w <= 18'h0E000; 9'd395: w <= 18'h10400;
    9'd396: w <= 18'h1D400; 9'd397: w <= 18'h01A28; 9'd398: w <= 18'h1C400; 9'd399: w <= 18'h01B92; 9'd400: w <= 18'h07400; 9'd401: w <= 18'h01A28;
    9'd402: w <= 18'h0080A; 9'd403: w <= 18'h00A28; 9'd448: w <= 18'h20271; 9'd449: w <= 18'h21360; 9'd450: w <= 18'h22358; 9'd451: w <= 18'h00A00;
    9'd452: w <= 18'h202EE; 9'd453: w <= 18'h217BC; 9'd454: w <= 18'h22608; 9'd455: w <= 18'h00A00; 9'd456: w <= 18'h20465; 9'd457: w <= 18'h21A50;
    9'd458: w <= 18'h22844; 9'd459: w <= 18'h00A00; 9'd468: w <= 18'h20444; 9'd469: w <= 18'h21698; 9'd470: w <= 18'h2266C; 9'd471: w <= 18'h00A00;
    9'd472: w <= 18'h2020D; 9'd473: w <= 18'h21320; 9'd474: w <= 18'h22314; 9'd475: w <= 18'h00A00; 9'd476: w <= 18'h202EE; 9'd477: w <= 18'h21672;
    9'd478: w <= 18'h22608; 9'd479: w <= 18'h00A00; 9'd480: w <= 18'h20465; 9'd481: w <= 18'h21898; 9'd482: w <= 18'h22844; 9'd483: w <= 18'h00A00;
    9'd484: w <= 18'h2028A; 9'd485: w <= 18'h2141C; 9'd486: w <= 18'h223F8; 9'd487: w <= 18'h00A00; 9'd488: w <= 18'h20326; 9'd489: w <= 18'h21540;
    9'd490: w <= 18'h2252C; 9'd491: w <= 18'h00A00; 9'd492: w <= 18'h2041C; 9'd493: w <= 18'h21698; 9'd494: w <= 18'h2266C; 9'd495: w <= 18'h00A00;
    9'd496: w <= 18'h20271; 9'd497: w <= 18'h21360; 9'd498: w <= 18'h22358; 9'd499: w <= 18'h00A00; 9'd500: w <= 18'h202EE; 9'd501: w <= 18'h217BC;
    9'd502: w <= 18'h22608; 9'd503: w <= 18'h00A00; 9'd504: w <= 18'h20465; 9'd505: w <= 18'h21A50; 9'd506: w <= 18'h22844; 9'd507: w <= 18'h00A00;
    default: w <= 18'h00A00;
    endcase
    // ---- follow_rom end
    always @(posedge clk) begin
        if (ex2 && (w[17] || op == 3'd3)) rf[w[16:12]] <= wd;
        mq <= rf[w[16:12]];
        if (!ev) snap <= now;
        if (ph3 == 2'd1 && !w[17] && op == 3'd0) acc <= 28'd0;
        else if (ex2 && !w[17] && op < 3'd3) acc <= acc + (mq ^ {28{sub}}) + {27'd0, sub};
        if (rst || FOLLOW == 0) begin
            ph3 <= 2'd0; pc <= {3'b111, m, 2'b00};
            ev <= 1'b0; fsp <= 1'b0; ext_f <= 12'd0; rm1 <= 12'hFFF; pad <= 1'b0; hit <= 1'b0; in_f <= 1'b0; r60 <= 1'b0; ini <= 1'b0; cm <= 1'b0; dead <= 1'b1; known <= 1'b0; njmp <= 8'd0; h_len <= 12'd0;
        end else begin
            ph3 <= ex2 ? 2'd0 : ph3 + 2'd1;
            if (ph3 == 2'd1) pc <= pc + 9'd1;
            else if (ex2 && !w[17] && op == 3'd5 && cond) pc <= w[8:0];
            if (out) case (w[3:0])
                4'd2:  h_len <= acc[11:0];
                4'd3:  ext_f <= acc[11:0];
                4'd4:  rm1 <= acc[11:0];
                4'd5:  in_f <= neg;
                4'd6:  r60 <= neg;
                4'd7:  ini <= 1'b1;
                4'd9:  njmp <= acc[7:0];
                4'd11: cm <= neg;
                4'd12: dead <= neg;
                4'd13: known <= 1'b1;
                default: ;
            endcase
            if (cs[2] ^ cs[1]) ev <= 1'b1; else if (out && w[3:0] == 4'd0) ev <= 1'b0;
            if (fs) fsp <= 1'b1; else if (out && w[3:0] == 4'd1) fsp <= 1'b0;
            if (pad_done) begin pad <= 1'b0; hit <= 1'b0; end
            else if (out && w[3:0] == 4'd8) pad <= 1'b1;
            else if (out && w[3:0] == 4'd10) hit <= 1'b1;
        end
    end

    // ---- pixel phase and counters
    reg  [2:0]  ph = 3'd0;
    wire [2:0]  ph_n = (ph == gear[2:0] - 3'd1) ? 3'd0 : ph + 3'd1;
    reg  [3:0]  wait_n = 4'd0;
    reg  [11:0] hc = 12'd0;
    reg  [10:0] vc = 11'd0;
    reg         ha = 1'b0, hsy = 1'b0, va = 1'b0, vsy = 1'b0;    // hc is in the active pixels, in the sync pulse; vc in the active lines, in the sync lines
    reg         vs_on = 1'b0;                // T390 D1: vsy, taken where the sync pulse starts and kept until the next one
    reg  [11:0] ex = 12'd0;                  // the pixels this line still stands at cx = 1
    reg         mr = 1'b0, e1 = 1'b0;        // the line is one of the first r; its one pixel more is still to come
    wire last_h = hc == htot_m1;
    wire last_v = vc == vtot_m1;
    wire mr_n = last_v ? !rm1[11] : mr && vc != rm1[10:0];
    always @(posedge clk) begin
        fs <= 1'b0; pad_done <= 1'b0; vlast <= last_v;
        if (rst) begin
            running <= 1'b0; aligned <= 1'b0; wait_n <= 4'd0; ph <= 3'd0; ce <= 1'b0; ph_e <= 3'd0; mr <= 1'b0; e1 <= 1'b0;
            ha <= 1'b0; hsy <= 1'b0; va <= 1'b0; vsy <= 1'b0; vs_on <= 1'b0; bp1 <= 1'b0;
            hc <= 12'd0; vc <= 11'd0; de <= 1'b0; hs <= 1'b0; vs <= 1'b0; cx <= 12'd0; cy <= 11'd0; rgb <= 24'd0;
        end else if (!running) begin
            wait_n <= wait_n + 4'd1;
            ex <= ext_f;
            if (wait_n == 4'd8 && valid && (ini || !fo)) begin running <= 1'b1; ce <= (gear == 4'd1); ph <= 3'd0; end
        end else begin
            ph <= ph_n;
            ce <= (ph_n == gear[2:0] - 3'd1);
            ph_e <= ce ? 3'd0 : ph_e + 3'd1;
            if (ce) begin
                de <= ha && va;
                hs <= hsy ~^ hpol;
                vs <= vs_on ~^ vpol;
                cx <= hc;
                cy <= vc;
                if (do_align) begin
                    hc <= xact0; vc <= yact0; aligned <= 1'b1;
                    ha <= 1'b1; va <= 1'b1; hsy <= 1'b0; vsy <= 1'b0; vs_on <= 1'b0; bp1 <= 1'b0;
                end else if (last_h) begin
                    hc <= 12'd0; ha <= 1'b0; hsy <= 1'b0;
                    ex <= ext_f;
                    if (pad && bp1 && !hit) e1 <= mr;                       // the line repeats
                    else begin
                        mr <= mr_n; e1 <= mr_n; bp1 <= 1'b0;
                        pad_done <= bp1;
                        vc <= last_v ? 11'd0 : vc + 11'd1; fs <= last_v;
                        if (last_v) va <= 1'b0; else if (vc == yact0_m1) va <= 1'b1;
                        if (last_v) vsy <= 1'b0; else if (vc == vs0_m1) vsy <= 1'b1; else if (vc == vs1_m1) begin vsy <= 1'b0; bp1 <= 1'b1; end
                    end
                end else if (hc == 12'd1 && (ex != 12'd0 || e1)) begin
                    e1 <= 1'b0; if (!e1) ex <= ex - 12'd1;
                end else begin
                    hc <= hc + 12'd1;
                    if (hc == xact0_m1) ha <= 1'b1;
                    if (hc == hs0_m1) begin hsy <= 1'b1; vs_on <= vsy; end else if (hc == hs1_m1) hsy <= 1'b0;
                end
            end
        end
    end
endmodule
