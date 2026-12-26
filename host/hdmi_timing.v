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
// (they replaced the 768 / 45 of vic_scaler's fixed 1080p). hs/vs have the mode's polarity. rgb is black.
//
// For the encoder: sx_e = g * B (first active TMDS clock of the line), fw_m1 = g * htot - 1, sy = Bv, ey = Bv + vact = vtot, and the
// phase ph_e: clocks since the pixel registers last changed, so that g * cx + ph_e is the position in TMDS clocks.
// T370 (FOLLOW = 1, `fol` taken with the mode): the frame follows the core with a constant geometry. The pixel clock and the number of lines stay the row's;
// the length of the line is the core's frame divided by the lines, and the remainder makes the first r lines of every frame one pixel longer. The pixels are added at
// cx = 1 of the front porch (cx stands there), so a followed row has a front porch of HFP_MIN pixels in cx and everything behind cx = 1 is where it always is.
//   t    the core's frame in pixels: the mean of 32 frames. A new rate (more than a pixel per line away, twice in a row) is taken at once, a smaller difference by an eighth
//   c    every 16 frames, for all 16: a 256th of the phase error (lines and pixels since the core's last frame end, set point 21/32 of the frame as T188), at most two pixels a line
// A line length outside HFP_MIN .. 17/16 of the row's: the row as it is in the table. No core event (menu, reset): the last geometry stays. A rate that moves the
// line by more than 32 pixels (50 / 60 Hz), or a first measurement right after a start, gives one long frame that takes the phase at once.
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

    // ---- the mode: captured while rst, derived values a clock later (rst is held for several clocks, running waits for them)
    reg  [3:0]   m = 4'd2;
    reg          fo = 1'b0;
    localparam [11:0] HFP_MIN = 12'd8;
    reg  [11:0]  hfp_e = 12'd0, ext_nom = 12'd0;     // the front porch in cx; what the table's line has more
    reg  [12:0]  h_max = 13'd0, h_60 = 13'd0;        // the longest line followed; below h_60 a 50 Hz television row runs near 60 Hz
    reg  [12:0]  h_tab = 13'd0;
    reg          r60 = 1'b0;                         // the followed line is shorter than h_60
    assign mode_q = m;
    assign valid = hm_valid(m);
    wire do_align = align && hm_locked(m);
    // T164 run 1126 (cpc -0.165 ns, nes -0.039 ns at 150 MHz: m -> table -> four-term sums -> vtot_m1 / htot_m1): the row is registered
    // before the sums. One clock more for the derived values; m is captured while rst and is stable for many clocks before rst falls.
    reg  [104:0] row = 105'd0;
    always @(posedge clk) row <= hm_row(m);
    wire [6:0]  r_vic   = row[104:98];
    wire [3:0]  r_gear  = row[97:94];
    wire [11:0] r_hact  = row[93:82];
    wire [11:0] r_hfp   = row[81:70];
    wire [11:0] r_hsync = row[69:58];
    wire [11:0] r_hbp   = row[57:46];
    wire        r_hpol  = row[45];
    wire [10:0] r_vact  = row[44:34];
    wire [10:0] r_vfp   = row[33:23];
    wire [10:0] r_vsync = row[22:12];
    wire [10:0] r_vbp   = row[11:1];
    wire        r_vpol  = row[0];
    reg  [11:0] hfp, hs0, hs1, htot_m1;      // hs0 .. hs1 - 1: the sync pulse
    reg         hpol, vpol;
    reg  [10:0] vfp_r, vs0, vs1, vtot_m1;
    reg  [3:0]  wait_n = 4'd0;
    wire [12:0] htot = {1'b0, htot_m1} + 13'd1;
    always @(posedge clk) begin
        if (rst) begin m <= mode; fo <= fol && (FOLLOW != 0); end
        hfp_e <= fo ? HFP_MIN : r_hfp;
        ext_nom <= fo ? r_hfp - HFP_MIN : 12'd0;
        h_tab <= {1'b0, htot_m1} + {1'b0, ext_nom} + 13'd1;
        h_max <= h_tab + {4'd0, h_tab[12:4]};
        h_60  <= h_tab - {4'd0, h_tab[12:4]} - {5'd0, h_tab[12:5]};
        vic <= r60 && m == 4'd13 ? 7'd4 : r60 && m == 4'd14 ? 7'd16 : r_vic;          // the 60 Hz code of the same resolution
        gear <= r_gear; hact <= r_hact; vact <= r_vact; hpol <= r_hpol; vpol <= r_vpol;
        rate <= hm_rate(m);
        hfp <= hfp_e; hs0 <= hfp_e; hs1 <= hfp_e + r_hsync;
        xact0 <= hfp_e + r_hsync + r_hbp;
        htot_m1 <= hfp_e + r_hsync + r_hbp + r_hact - 12'd1;
        vs0 <= r_vfp; vs1 <= r_vfp + r_vsync;
        yact0 <= r_vfp + r_vsync + r_vbp;
        vtot_m1 <= r_vfp + r_vsync + r_vbp + r_vact - 11'd1;
        sy_e <= r_vfp + r_vsync + r_vbp;
        ey_e <= r_vfp + r_vsync + r_vbp + r_vact;
    end
    // the encoder's TMDS-clock positions: g x
    function [12:0] times_g(input [11:0] v, input [3:0] g);
        case (g)
        4'd1:    times_g = {1'b0, v};
        4'd2:    times_g = {v, 1'b0};
        4'd3:    times_g = {v, 1'b0} + {1'b0, v};
        4'd4:    times_g = {v[10:0], 2'b00};
        default: times_g = {v[10:0], 2'b00} + {1'b0, v};     // 5
        endcase
    endfunction
    always @(posedge clk) begin
        sx_e  <= times_g(xact0, gear);
        fw_m1 <= times_g(htot_m1 + 12'd1, gear) - 13'd1;
    end

    // ---- T370: the frame follows the core (see the header)
    wire [10:0] vtot = ey_e;
    reg  [15:0] s_a = 16'd0;                 // 21 x vtot, two stages after the row (m is stable long before running)
    reg  [11:0] s_l = 12'd0;                 // `age` in the last long line: the frame then starts at the set point
    reg  [11:0] age_lim = 12'd0;             // 1.5 frames without a core event: the core does not run
    always @(posedge clk) begin
        s_a     <= {vtot, 4'd0} + {3'd0, vtot, 2'd0} + {5'd0, vtot};
        s_l     <= {1'b0, s_a[15:5]} + {1'b0, vs1} + 12'd1;
        age_lim <= {1'b0, vtot} + {2'b00, vtot[10:1]};
    end
    (* ASYNC_REG = "TRUE" *) reg [2:0] cs = 3'd0;
    always @(posedge clk) cs <= {cs[1:0], core_tgl};
    wire        cev = cs[2] ^ cs[1];
    wire        go = fo && running;
    reg         cseen = 1'b0;                // a core event since the last line end
    reg  [11:0] age = 12'hFFF;               // lines since the last core event
    reg         dead = 1'b1;
    always @(posedge clk) dead <= age > age_lim;

    // the core's frame in pixels: tm, the mean of 32
    reg  [21:0] pc = 22'd0;                  // pixels since the last core event
    reg  [26:0] wc = 27'd0;
    reg  [4:0]  nev = 5'd0;
    reg         wrun = 1'b0, tm_v = 1'b0;
    reg  [21:0] tm = 22'd0;
    always @(posedge clk) begin
        tm_v <= 1'b0;
        if (cev) pc <= 22'd0; else if (ce && !(&pc)) pc <= pc + 22'd1;
        if (ce) wc <= wc + 27'd1;
        if (!go || dead) wrun <= 1'b0;
        else if (cev) begin
            nev <= nev + 5'd1;
            if (!wrun || nev == 5'd31) begin nev <= 5'd0; wc <= {26'd0, ce}; end
            if (wrun && nev == 5'd31) begin tm <= wc[26:5]; tm_v <= 1'b1; end
            wrun <= 1'b1;
        end
    end
    reg  [21:0] t = 22'd0, tc = 22'd0;       // the frame in use, a new rate seen once
    reg         known = 1'b0, cand = 1'b0, far_t = 1'b0, far_c = 1'b0, v1 = 1'b0, v2 = 1'b0;
    reg  signed [22:0] d_t = 23'sd0, d_c = 23'sd0;
    wire signed [22:0] vts = $signed({12'd0, vtot});
    reg         relk = 1'b0;                 // a new rate, not yet taken by the divider
    reg         relk_clr = 1'b0;
    always @(posedge clk) begin
        v1 <= tm_v; v2 <= v1;
        d_t <= $signed({1'b0, tm}) - $signed({1'b0, t});
        d_c <= $signed({1'b0, tm}) - $signed({1'b0, tc});
        far_t <= d_t > vts || d_t < -vts;
        far_c <= d_c > vts || d_c < -vts;
        if (relk_clr) relk <= 1'b0;
        if (!go) begin known <= 1'b0; cand <= 1'b0; relk <= 1'b0; v1 <= 1'b0; v2 <= 1'b0; end
        else if (v2) begin
            cand <= 1'b0;
            if (known && !far_t) t <= t + {{2{d_t[22]}}, d_t[22:3]};
            else if (!known || (cand && !far_c)) begin t <= tm; known <= 1'b1; relk <= 1'b1; end
            else begin tc <= tm; cand <= 1'b1; end
        end
    end

    // the next frame's line: (t + c) / vtot, a bit a clock
    reg         fs = 1'b0;                   // a frame has started
    reg  [21:0] ph_s = 22'd0;
    reg  [3:0]  g = 4'd0;
    reg  [4:0]  dn = 5'd0;
    reg  [3:0]  fcnt = 4'd0;
    reg  [6:0]  ftot = 7'd0;                 // frames since the start (saturates): the screen is still taking the picture
    reg  signed [23:0] sp = 24'sd0, err = 24'sd0;
    reg         neg = 1'b0, rk = 1'b0, ok = 1'b0, big = 1'b0;
    reg  signed [15:0] c = 16'sd0;
    reg  [21:0] q = 22'd0;
    reg  [10:0] rem = 11'd0;
    wire [12:0] tr = {1'b0, rem, q[21]} - {2'b00, vtot};
    wire signed [15:0] c_max = $signed({4'd0, vtot, 1'b0});
    reg  signed [13:0] dx = 14'sd0, dl = 14'sd0;
    reg  [11:0] ext_n = 12'd0, ext_n1 = 12'd1, ext_f = 12'd0, ext_f1 = 12'd1;   // pixels added to a line, and with the one more: the next frame's, this frame's
    reg  [10:0] r_n = 11'd0;
    reg         in_n = 1'b0, in_f = 1'b0, jmp_n = 1'b0, jmp_clr = 1'b0;
    always @(posedge clk) begin
        relk_clr <= 1'b0;
        if (jmp_clr) jmp_n <= 1'b0;
        if (!go) begin
            g <= 4'd0; fcnt <= 4'd0; ftot <= 7'd0; in_n <= 1'b0; jmp_n <= 1'b0; r_n <= 11'd0;
            ext_n <= ext_nom; ext_n1 <= ext_nom + 12'd1;
        end else begin
            if (fs) begin
                ph_s <= pc; fcnt <= fcnt + 4'd1;
                if (!(&ftot)) ftot <= ftot + 7'd1;
                if (known && (fcnt == 4'd0 || relk)) g <= 4'd1;
            end
            case (g)
            4'd1: begin rk <= relk; relk_clr <= relk; sp <= $signed({3'b000, t[21:1]}) + $signed({5'd0, t[21:3]}); g <= 4'd2; end
            4'd2: begin sp <= sp + $signed({7'd0, t[21:5]}); g <= 4'd3; end
            4'd3: begin err <= $signed({2'b00, ph_s}) - sp; g <= 4'd4; end
            4'd4: begin sp <= err + $signed({3'b000, t[21:1]}); g <= 4'd5; end
            4'd5: begin if (sp[23]) err <= err + $signed({2'b00, t}); g <= 4'd6; end
            4'd6: begin c <= dead ? 16'sd0 : -(err >>> 8); g <= 4'd7; end
            4'd7: begin if (c > c_max) c <= c_max; else if (c < -c_max) c <= -c_max; g <= 4'd8; end
            4'd8: begin q <= t + {{6{c[15]}}, c}; rem <= 11'd0; dn <= 5'd21; g <= 4'd9; end
            4'd9: begin
                q <= {q[20:0], ~tr[12]}; rem <= tr[12] ? {rem[9:0], q[21]} : tr[10:0];
                dn <= dn - 5'd1; if (dn == 5'd0) g <= 4'd10;
            end
            4'd10: begin ok <= q >= {10'd0, htot_m1} && q <= {9'd0, h_max}; dx <= $signed({1'b0, q[12:0]}) - $signed({2'b00, htot_m1}) - 14'sd1; g <= 4'd11; end
            4'd11: begin dl <= dx - $signed({2'b00, ext_f}); g <= 4'd12; end
            4'd12: begin big <= dl > 14'sd32 || dl < -14'sd32; ok <= ok && !dx[13]; g <= 4'd13; end
            4'd13: begin
                in_n <= ok; ext_n <= ok ? dx[11:0] : ext_nom; r_n <= ok ? rem : 11'd0;
                jmp_n <= ok && rk && !dead && (big || !(&ftot)); g <= 4'd14;
            end
            4'd14: begin ext_n1 <= ext_n + 12'd1; g <= 4'd0; end
            default: ;
            endcase
        end
    end
    reg  [10:0] rl = 11'd0;                  // the lines with one pixel more that are still to come
    reg  [11:0] ex = 12'd0;                  // the pixels this line still stands at cx = 1
    reg         pad = 1'b0, hit = 1'b0;      // the long frame: the first line of the back porch repeats until the core's phase is there
    reg  [11:0] padn = 12'd0;
    reg  [7:0]  njmp = 8'd0;
    reg  [11:0] h_len = 12'd0;
    always @(posedge clk) begin
        hit <= (age >= s_l && age < s_l + 12'd16) || dead || padn[11];
        h_len <= htot_m1 + 12'd1 + ext_f;
        r60 <= in_f && {1'b0, h_len} < h_60;
    end
    assign fol_st = {njmp, 1'b0, dead, known, in_f, h_len};

    // ---- pixel phase and counters
    reg  [2:0]  ph = 3'd0;
    wire [2:0]  ph_n = (ph == gear[2:0] - 3'd1) ? 3'd0 : ph + 3'd1;
    reg  [11:0] hc = 12'd0;
    reg  [10:0] vc = 11'd0;
    wire last_h = hc == htot_m1;
    always @(posedge clk) begin
        if (cev) cseen <= 1'b1;
        fs <= 1'b0; jmp_clr <= 1'b0;
        if (rst) begin
            age <= 12'hFFF; cseen <= 1'b0; pad <= 1'b0; padn <= 12'd0; njmp <= 8'd0; rl <= 11'd0; in_f <= 1'b0;
            running <= 1'b0; aligned <= 1'b0; wait_n <= 4'd0; ph <= 3'd0; ce <= 1'b0; ph_e <= 3'd0;
            hc <= 12'd0; vc <= 11'd0; de <= 1'b0; hs <= 1'b0; vs <= 1'b0; cx <= 12'd0; cy <= 11'd0; rgb <= 24'd0;
        end else if (!running) begin
            wait_n <= wait_n + 4'd1;
            ex <= ext_nom; ext_f <= ext_nom; ext_f1 <= ext_nom + 12'd1;
            if (wait_n == 4'd8 && valid) begin running <= 1'b1; ce <= (gear == 4'd1); ph <= 3'd0; end
        end else begin
            ph <= ph_n;
            ce <= (ph_n == gear[2:0] - 3'd1);
            ph_e <= ce ? 3'd0 : ph_e + 3'd1;
            if (ce) begin
                de <= (hc >= xact0) && (vc >= yact0);
                hs <= (hc >= hs0 && hc < hs1) ? hpol : ~hpol;
                vs <= (vc >= vs0 && vc < vs1) ? vpol : ~vpol;
                cx <= hc;
                cy <= vc;
                if (do_align) begin
                    hc <= xact0; vc <= yact0; aligned <= 1'b1;
                end else if (last_h) begin
                    hc <= 12'd0;
                    age <= cseen ? 12'd0 : (&age ? age : age + 12'd1); cseen <= cev;
                    ex <= rl != 11'd0 ? ext_f1 : ext_f;
                    if (rl != 11'd0) rl <= rl - 11'd1;
                    if (pad && vc == vs1 && !hit) padn <= padn + 12'd1;
                    else if (vc == vtot_m1) begin
                        vc <= 11'd0; fs <= 1'b1;
                        ext_f <= ext_n; ext_f1 <= ext_n1; in_f <= in_n; ex <= r_n != 11'd0 ? ext_n1 : ext_n; rl <= r_n != 11'd0 ? r_n - 11'd1 : 11'd0;
                        pad <= jmp_n; padn <= 12'd0; jmp_clr <= jmp_n;
                        if (jmp_n) njmp <= njmp + 8'd1;
                    end else begin
                        vc <= vc + 11'd1;
                        if (vc == vs1) pad <= 1'b0;
                    end
                end else if (hc == 12'd1 && ex != 12'd0) begin
                    ex <= ex - 12'd1;
                end else
                    hc <= hc + 12'd1;
            end
        end
    end
endmodule
