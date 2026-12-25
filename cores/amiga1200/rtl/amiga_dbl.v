// T344: is the chipset in a doubled mode (DBLPAL, DBLNTSC, Multiscan / Productivity: a line of about half the length, over 400 lines a frame, a pixel of a 640 wide screen is one 28 MHz tick),
// and where amiga_fb's 720 x 540 window lies then. Written for this project. The same file in both cores (cores/amiga/rtl/trx, cores/amiga1200/rtl).
//
// The registers come from Agnus' beam counter; the display window (diw) as minimig.v snoops it: {vstop[10:0], vstrt[10:0], hstop[8:0], hstrt[8:0]}, 140 ns units (4 ticks) and lines.
// The driver of the mode moves the blanking, so the window is placed from the blanking stops and not from an origin measured once: tick after hblank = 4 * (h - (hbstop - 11)),
// line after vblank = v - (vbstop + 2). With the fixed blanking of PAL and NTSC (hbstop 102, vbstop 25 / 20) these are the origins the A1200's picture window has (182 hires pixels; 27 / 22 lines).
// The middle of the display window goes to the middle of the buffer. Where the stream starts later than that the first line goes to the row dbl_top (black above), and a line starts at column 0.
// A new display window counts when 16 frames in a row began with it (a copper that writes DIWSTRT and DIWHIGH one after the other, a split screen), at once when the mode begins.
`timescale 1ns / 1ps
module amiga_dbl #(
    parameter [3:0] LOOKS = 4'd15                    // the frames in a row, less one, a new display window has to stand (the bench takes fewer)
) (
    input  wire        clk,
    input  wire        ce28,
    input  wire        vblank,
    input  wire        varbeam,                      // BEAMCON0 VARBEAMEN
    input  wire [8:0]  htotal,                       // 140 ns units (HTOTAL << 1)
    input  wire [10:0] vtotal,
    input  wire [8:0]  hbstop,
    input  wire [10:0] vbstop,
    input  wire [39:0] diw,
    output reg         dbl = 1'b0,                   // changes at the end of a frame only
    output reg  [9:0]  dbl_x = 10'd0,
    output reg  [9:0]  dbl_y = 10'd0,
    output reg  [9:0]  dbl_top = 10'd0
);
    reg        vb_d = 1'b1;
    reg        on = 1'b0;
    reg        new_on = 1'b0;                        // the mode began: the next look counts at once
    reg [3:0]  same = 4'd0;
    reg [39:0] seen = 40'd0;
    reg signed [12:0] mx = 13'sd0, my = 13'sd0;      // the middle of the display window: ticks after hblank - 360, lines after vblank - 270
    reg        ok = 1'b0;
    reg [11:0] xmax = 12'd0;                         // the last start with which 720 ticks (the padding after the line included) end before the next line begins: 8 ticks a colour clock
    reg [2:0]  st = 3'd0;
    wire [10:0] vsum = diw[39:29] + diw[28:18];      // two lines of at most 11 bits: a doubled frame has less than 1024 lines
    wire [9:0]  hsum = {1'b0, diw[17:9]} + {1'b0, diw[8:0]};
    always @(posedge clk) if (ce28) begin
        vb_d <= vblank;
        xmax <= {1'b0, htotal[8:1], 3'b000} - 12'd728;
        on <= varbeam && (htotal[8:1] < 8'd160) && (htotal[8:1] >= 8'd92) && (vtotal >= 11'd400);
        mx <= $signed({2'b00, hsum, 1'b0}) - $signed({2'b00, hbstop, 2'b00}) + 13'sd44 - 13'sd360;
        my <= $signed({3'b000, vsum[10:1]}) - $signed({2'b00, vbstop}) - 13'sd272;
        ok <= (diw[17:9] > diw[8:0]) && (diw[39:29] > diw[28:18]);
        if (!vb_d && vblank) begin                   // between two frames: amiga_fb takes these as the next one starts
            dbl <= on;
            new_on <= on & ~dbl;
        end
        // the look: as the blanking ends, for the frame after this one (three clocks for mx, my)
        if (vb_d && !vblank) begin
            seen <= diw;
            same <= (diw == seen) ? (same == LOOKS ? same : same + 4'd1) : 4'd0;
            st <= 3'd1;
        end else if (st != 3'd0) st <= (st == 3'd4) ? 3'd0 : st + 3'd1;
        if (st == 3'd4 && ok && diw == seen && (same == LOOKS || new_on)) begin
            dbl_x   <= mx < 0 ? 10'd0 : (mx > $signed({1'b0, xmax}) ? xmax[9:0] : mx[9:0]);
            dbl_y   <= my < 0 ? 10'd0 : (my > 13'sd1023 ? 10'd1023 : my[9:0]);
            dbl_top <= my < 0 ? (my < -13'sd270 ? 10'd270 : -my[9:0]) : 10'd0;
        end
    end
endmodule

// The machine's rate from its raw syncs: 60 Hz with fewer than 288 lines from one vertical sync to the next (T259 D8); a doubled mode has 400 lines or more, there fewer than 550 is 60 Hz
// (DBLNTSC and Multiscan have 478 to 525 lines, DBLPAL 573 and more).
module amiga_rate (
    input  wire clk,
    input  wire hs,                                   // high = active
    input  wire vs,
    output reg  v60 = 1'b0
);
    reg        hs_d = 1'b0, vs_d = 1'b0;
    reg  [9:0] n = 10'd0;
    always @(posedge clk) begin
        hs_d <= hs; vs_d <= vs;
        if (vs && !vs_d) begin v60 <= (n < 10'd288) || (n >= 10'd400 && n < 10'd550); n <= 10'd0; end
        else if (hs && !hs_d && n != 10'h3FF) n <= n + 10'd1;
    end
endmodule

// The screen mode as MiSTer's Minimig core reports it (UIO_GET_VMODE, Minimig.sv scr_*), the key of a record of Minimig_vadjust.dat (T364):
// [11:0] the ticks of a line between two horizontal blankings, [23:12] the lines between two vertical blankings (interlace: of both fields), [25:24] {superhires, hires}.
module amiga_vmode (
    input  wire        clk,
    input  wire        ce28,
    input  wire        hs,                            // low = active, as Agnus gives them
    input  wire        vs,
    input  wire        hblank,
    input  wire        vblank,
    input  wire        lace,
    input  wire        field1,
    input  wire [1:0]  res,
    output reg  [25:0] key = 26'd0                    // changes where a frame starts
);
    reg         hb_d = 1'b1, vb_d = 1'b1, hs_d = 1'b1;
    reg  [10:0] hn = 11'd0, hl = 11'd0;
    reg  [10:0] vn = 11'd0, v1 = 11'd0;
    reg  [11:0] vl = 12'd0;
    wire        vb = vblank | ~vs;
    wire        ln = hs_d & ~hs;                      // a line begins with its sync
    always @(posedge clk) if (ce28) begin
        hb_d <= hblank; vb_d <= vb; hs_d <= hs;
        hn <= hblank ? 11'd0 : hn + 11'd1;
        if (hblank & ~hb_d) hl <= hn;
        if (vb_d & ~vb) begin
            vn <= {10'd0, ln};
            key <= {res, vl, 1'b0, hl};
        end else if (ln) vn <= vn + 11'd1;
        if (vb & ~vb_d) begin
            if (lace & field1) v1 <= vn;
            else begin vl <= {1'b0, vn} + {1'b0, v1}; v1 <= 11'd0; end
        end
    end
endmodule
