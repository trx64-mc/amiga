// The frame writer against the one of release 0.8.0 (T364 S3; ref_*_0.8.0.v is that file with its module renamed): one raster with random pixels and random sprite bits into both, each with a DDR2
// port of its own that stalls. After every frame both report, the two buffers are compared pixel by pixel. The rows and columns 0.8.0 did not write in that frame (it left what was there) have to be black in the
// new one: the one difference. The comparison begins with the 9th frame: until then the new writer blackens what surrounds the picture in its three buffers, and a frame whose lines have to wait for that
// is not reported. One mode a run (+mode, below), as the two choose pairs differently where a mode changes.
`timescale 1ps/1ps
module tb_fbref;
`ifdef A1200
    localparam P32 = 1; localparam BL = 20; localparam CB = 8;
`else
    localparam P32 = 0; localparam BL = 19; localparam CB = 4;
`endif
    localparam WPR = P32 ? 180 : 90;
    integer mode = 0, nf = 7, f1st = 0, fix = 1, wv = 1, crop = 0;
    reg sys = 0, ui = 0;
    always #15859 sys = ~sys;
    always #6667 ui = ~ui;
    reg [3:0] ced = 0; reg ce = 0;
    always @(posedge sys) begin ced <= ced == 9 ? 0 : ced + 1; ce <= ced != 9; end
    integer len = 1816, hbl = 308, vbl = 26, tot = 313, h = 0, v = 0, tt = 0, errors = 0;
    reg lace = 0, f1 = 0, dbl = 0, hb = 1, vb = 1, rst = 1, spr = 0; reg [9:0] dx = 0, dy = 0, dt = 0;
    reg [23:0] vid = 0; reg [34:0] win = {1'b0, 10'd270, 7'd90, 8'd10, 9'd36};
    initial begin
        void'($value$plusargs("mode=%d", mode)); void'($value$plusargs("f1=%d", f1st)); void'($value$plusargs("fix=%d", fix)); void'($value$plusargs("wv=%d", wv)); void'($value$plusargs("crop=%d", crop));
        f1 = f1st;
        case (mode)
        0: ;                                         // PAL
        1: begin tot = 263; vbl = 21; end            // NTSC
        2: lace = 1;                                 // PAL, interlace
        3: begin lace = 1; tot = 263; vbl = 21; end  // NTSC, interlace: the fields differ by a line
        4: begin dbl = 1; len = 908; hbl = 124; tot = 625; vbl = 30; dx = 40; dy = 12; end                 // DBLPAL
        5: begin dbl = 1; len = 908; hbl = 124; tot = 525; vbl = 40; dx = 25; dt = 33; end                 // DBLNTSC, black above
        endcase
`ifdef A1200
        if (crop == 1) win = {1'b0, 10'd200, 7'd60, 8'd20, 9'd77};
        if (crop == 2) win = {1'b0, 10'd216, 7'd80, 8'd15, 9'd118};                                        // the window ends after the line
`endif
        #1000000 rst = 0;
    end
    integer rx = 0, ry = 0;
    always @(posedge sys) if (ce) begin
        h <= h == len - 1 ? 0 : h + 1;
        if (h == len - 1) begin
            v <= v == tot - 1 ? 0 : v + 1;
            if (v == tot - 1 && lace) begin f1 <= ~f1; tot = (tot & ~1) | (f1 ? 0 : 1); end
        end
        hb <= h < hbl; if (h == hbl) vb <= v < vbl;
        tt = h == hbl ? 0 : tt + 1;
        if (tt[0] || dbl) begin                      // a hires pixel stands for two ticks; sprites are blocks of 16 x 8 at a new place in every field
            vid <= $urandom;
            if (h == hbl + 1 && v[2:0] == 0) rx = $urandom_range(0, 1400);
            spr <= (tt - rx) >= 0 && (tt - rx) < 40 && v[3];
        end
    end
    // ---- the two writers
    wire [7:0] r = vid[23:16], g = vid[15:8], b = vid[7:0];
    wire [7:0] r5 = P32 ? r : {2{r[3:0]}}, g5 = P32 ? g : {2{g[3:0]}}, b5 = P32 ? b : {2{b[3:0]}};
    wire av0, av1; wire [26:0] aa0, aa1; wire [127:0] ad0, ad1; wire [15:0] am0, am1; wire ar0, ar1; wire fs0, fd0, fd1, fs1, fld1; wire [1:0] sb1, db1; wire [15:0] ov0, ov1; reg [1:0] wb0 = 0; reg [2:0] free = 3'b111;
    amiga_fb_ref #(.FB_BASE_W(27'd0), .BUF_STRIDE_W(27'd1 << BL)) old (
`ifdef A1200
        .skip_x(win[8:0]), .skip_y(win[16:9]), .cols_w(win[23:17]), .lines(win[32:24]),
`endif
        .sys_clk(sys), .sys_rst(rst), .ce28(ce), .r(r[CB-1:0]), .g(g[CB-1:0]), .b(b[CB-1:0]), .spr(spr), .hblank(hb), .vblank(vb), .lace(lace), .field1(f1), .weave(wv != 0), .mfix(fix != 0),
        .dbl(dbl), .dbl_x(dx), .dbl_y(dy), .dbl_top(dt), .enable(1'b1), .quiet(), .wb_idx(wb0), .frame_start_tgl(fs0), .frame_done_tgl(fd0), .field_tgl(), .frames(), .overruns(ov0),
        .ui_clk(ui), .ui_rst(1'b0), .a_valid(av0), .a_addr(aa0), .a_data(ad0), .a_mask(am0), .a_ready(ar0));
    amiga_fb #(.PX32(P32), .FB_BASE_W(27'd0), .BUF_LOG2(BL)) dut (.sys_clk(sys), .sys_rst(rst), .ce28(ce), .r(r5), .g(g5), .b(b5), .spr(spr), .hblank(hb), .vblank(vb), .lace(lace), .field1(f1),
        .weave(wv != 0), .mfix(fix != 0), .dbl(dbl), .dbl_x(dx), .dbl_y(dy), .dbl_top(dt), .win(win), .enable(1'b1), .quiet(), .free(free), .frame_start_tgl(fs1), .start_buf(sb1),
        .frame_done_tgl(fd1), .done_buf(db1), .field_tgl(fld1), .frames(), .losses(ov1), .ui_clk(ui), .ui_rst(1'b0), .a_valid(av1), .a_addr(aa1), .a_data(ad1), .a_mask(am1), .a_ready(ar1));
    reg [127:0] m0 [0:3*540*WPR-1], m1 [0:3*540*WPR-1]; reg [15:0] w0 [0:3*540*WPR-1];       // w0: the bytes the old one wrote since it took the buffer
    integer g0 = 0, g1 = 0, i, a, n0 = 0, n1 = 0;
    assign ar0 = av0 && g0 == 0; assign ar1 = av1 && g1 == 0;
    initial for (i = 0; i < 3*540*WPR; i = i + 1) begin m0[i] = {4{32'hDEADBEEF}}; m1[i] = {4{32'h12345678}}; w0[i] = 0; end
    reg [1:0] cur0 = 0;
    always @(posedge ui) begin
        if (g0 != 0) g0 <= g0 - 1; if (g1 != 0) g1 <= g1 - 1;
        if (ar0) begin a = (aa0 >> BL) * 540 * WPR + (aa0 & ((1 << BL) - 1)) / 8; for (i = 0; i < 16; i = i + 1) if (!am0[i]) begin m0[a][8*i +: 8] = ad0[8*i +: 8]; w0[a][i] = 1; end
            g0 <= $urandom_range(0, 9); if ($urandom_range(0, 2999) == 0) g0 <= 400; n0 = n0 + 1; end
        if (ar1) begin a = (aa1 >> BL) * 540 * WPR + (aa1 & ((1 << BL) - 1)) / 8; for (i = 0; i < 16; i = i + 1) if (!am1[i]) m1[a][8*i +: 8] = ad1[8*i +: 8];
            g1 <= $urandom_range(0, 9); if ($urandom_range(0, 2999) == 0) g1 <= 400; n1 = n1 + 1; end
    end
    integer fields = 0; reg on = 0, vbq = 1; reg [15:0] ov0b = 0, ov1b = 0;
    reg fs0q = 0, fd0q = 0, fd1q = 0; integer d0 = 0, d1 = 0, cmp = 0, blk = 0, diff, lost0 = 0; reg [1:0] rb0 = 0, rb1 = 0;
    always @(posedge sys) begin
        fs0q <= fs0; fd0q <= fd0; fd1q <= fd1;
        if (fs0 != fs0q) begin cur0 = wb0; for (i = 0; i < 540 * WPR; i = i + 1) w0[cur0 * 540 * WPR + i] = 0; wb0 <= wb0 == 2 ? 0 : wb0 + 1; end
        if (ce) begin vbq <= vb; if (vbq && !vb) begin fields = fields + 1; if (fields == 9) begin on = 1; ov0b = ov0; ov1b = ov1; end end end
        if (fd0 != fd0q && on) begin d0 = d0 + 1; rb0 = cur0; end
        if (fd1 != fd1q) begin if (on) begin d1 = d1 + 1; rb1 = db1; end free <= 3'b111 & ~(3'b001 << db1); end
        if (d0 == d1 && d0 != cmp) begin
            cmp = d0; diff = 0;
            for (i = 0; i < 540 * WPR * 16; i = i + 1) begin
                if (w0[rb0 * 540 * WPR + i / 16][i % 16]) begin
                    if (m0[rb0 * 540 * WPR + i / 16][8 * (i % 16) +: 8] !== m1[rb1 * 540 * WPR + i / 16][8 * (i % 16) +: 8]) begin
                        diff = diff + 1; if (diff < 4) $display("  frame %0d row %0d word %0d byte %0d: 0.8.0 %02x, new %02x", cmp, i / 16 / WPR, (i / 16) % WPR, i % 16, m0[rb0 * 540 * WPR + i / 16][8 * (i % 16) +: 8], m1[rb1 * 540 * WPR + i / 16][8 * (i % 16) +: 8]); end
                end else begin
                    blk = blk + 1;
                    if (m1[rb1 * 540 * WPR + i / 16][8 * (i % 16) +: 8] !== 0) begin diff = diff + 1; if (diff < 4) $display("  frame %0d row %0d word %0d: not black", cmp, i / 16 / WPR, (i / 16) % WPR); end
                end
            end
            if (diff != 0) errors = errors + 1;
        end
        if (d0 > d1 + 1 || d1 > d0 + 1) begin errors = errors + 1; $display("  the frames do not go together: %0d %0d", d0, d1); d0 = d1; cmp = d1; end
        if (cmp >= nf) begin
            if (ov0 != ov0b || ov1 != ov1b) begin errors = errors + 1; $display("  lines lost: 0.8.0 %0d, new %04x", ov0, ov1); end
            $display("%s tb_fbref errors=%0d core=%0d mode=%0d f1=%0d fix=%0d weave=%0d crop=%0d: %0d frames equal to 0.8.0, %0d bytes 0.8.0 left are black; words written %0d (0.8.0) %0d (new)", errors == 0 ? "PASS" : "FAIL", errors, P32 ? 1200 : 500, mode, f1st, fix, wv, crop, cmp, blk, n0, n1);
            $finish;
        end
    end
endmodule
