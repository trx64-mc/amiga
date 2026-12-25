// The bottom fill of the frame writer (amiga_fb.v, A500; -DA1200 the A1200's copy) in the normal 15 kHz modes: a screen with fewer lines than the one before leaves no old
// line below. The real module, a synthetic stream (1600 ticks a line, the colour names the window line and the field), a DDR2 side that takes every word, the whole buffers
// kept (every word of every row of the three buffers, sentinel = never written). Checked after each case, over all 3 x 540 rows and every word of a row:
//   1. no interlace: a frame of 270 lines, then a frame of 225 lines, into each of the three buffers: rows 0..449 hold their line, rows 450..539 are black
//   2. interlaced pairs: 270 + 270, then 225 + 225, 225 + 224 and 224 + 225 lines, the even field first and the odd field first (the buffer wb_idx moves after the first field):
//      the rows of a field's lines hold them, every other row is black (also the row the shorter field has no line for, and the rows the first field's fill reaches before the second
//      field writes over them)
//   3. a frame without a line, a frame whose lines all lie before the window: all 540 rows black
//   4. three frames of 225 lines back to back (the blanking of 20 lines between them): every frame complete (a done each), nothing lost
//   5. NTSC on a DDR2 side as slow as it gets under load (the lines just fit, the black rows do not fit into the blanking): after the first frames every frame of 231 lines is done
// and in every case: no write outside the three buffers, no line lost (overruns), one done toggle per frame or pair.
`timescale 1ns / 1ps
module tb_fbblack;
    reg sys_clk = 1'b0, ui_clk = 1'b0;
    always #5 sys_clk = ~sys_clk;
    always #3 ui_clk = ~ui_clk;
    reg slow = 1'b0; reg [3:0] sc = 4'd0; always @(posedge ui_clk) sc <= sc == 4'd12 ? 4'd0 : sc + 4'd1;
    wire slow_ok = ~slow | (sc < 4'd3);
    reg hblank = 1'b1, vblank = 1'b1, lace = 1'b0, field1 = 1'b0;
    reg [3:0] r = 4'd0, g = 4'd0, b = 4'd0;
    reg [1:0] wb_idx = 2'd0;
    wire fstart, fdone, ftgl, a_valid, quiet;
    wire [26:0] a_addr;
    wire [127:0] a_data;
    wire [15:0] overruns;
`ifdef A1200
    localparam integer RW = 1440, WPR = 180;
    localparam [26:0] BW = 27'h100000, W0 = 27'h2000000;
    wire [7:0] r8 = {r, r}, g8 = {g, g}, b8 = {b, b};
    amiga_fb #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dut (.skip_x(9'd36), .skip_y(8'd10), .cols_w(7'd90), .lines(9'd270),
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(1'b1), .r(r8), .g(g8), .b(b8), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
`else
    localparam integer RW = 720, WPR = 90;
    localparam [26:0] BW = 27'h80000, W0 = 27'd0;
    amiga_fb #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dut (
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(1'b1), .r(r), .g(g), .b(b), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
`endif
        .enable(1'b1), .quiet(quiet), .wb_idx(wb_idx), .frame_start_tgl(fstart), .frame_done_tgl(fdone), .field_tgl(ftgl), .frames(), .overruns(overruns),
        .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(), .ui_clk(ui_clk), .ui_rst(1'b0), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_ready(a_valid & slow_ok));
    // the buffers
    reg [127:0] mem [0:3*540*WPR-1];
    integer i;
    initial for (i = 0; i < 3 * 540 * WPR; i = i + 1) mem[i] = {4{32'hDEADBEEF}};
    wire [26:0] off = a_addr - W0;
    wire [26:0] bufw = off % BW;
    wire [1:0]  bufn = off / BW;
    wire [26:0] roww = bufw / RW;
    integer outside = 0;
    always @(posedge ui_clk) if (a_valid & slow_ok) begin
        if (bufn > 2 || roww > 539 || (bufw % RW) % 8 != 0) outside = outside + 1;
        else mem[(bufn * 540 + roww) * WPR + (bufw % RW) / 8] <= a_data;
    end
    integer fds = 0; reg fd_q = 1'b0;
    always @(posedge sys_clk) if (fdone !== fd_q) begin fds = fds + 1; fd_q = fdone; end
    // the word the writer stores for window line y of field f
    function [127:0] col(input integer y, input f);
        reg [3:0] cr, cg, cb; reg [31:0] p;
        begin
            cr = y[3:0]; cg = y[7:4]; cb = {3'b100, f};
`ifdef A1200
            p = {8'h00, cr, cr, cg, cg, cb, cb}; col = {4{p}};
`else
            p = {16'd0, cr, cr[3], cg, cg[3:2], cb, cb[3]}; col = {8{p[15:0]}};
`endif
        end
    endfunction
    // one field: 20 blanked lines, then 10 lines before the window and n lines in it (the colour is the window line)
    task field(input l, input f, input integer n);
        integer ln;
        reg [7:0] yy;
        begin
            lace = l; field1 = f; vblank = 1'b1; hblank = 1'b1;
            repeat (20 * 1600) @(posedge sys_clk);
            vblank = 1'b0;
            repeat (100) @(posedge sys_clk);
            for (ln = 0; ln < 10 + n; ln = ln + 1) begin
                hblank = 1'b0;
                yy = ln - 10; r = yy[3:0]; g = yy[7:4]; b = {3'b100, f};
                repeat (1560) @(posedge sys_clk);
                hblank = 1'b1;
                repeat (40) @(posedge sys_clk);
            end
            vblank = 1'b1;
        end
    endtask
    task settle; repeat (150000) @(posedge sys_clk); endtask
    integer errors = 0, bad, rr, ww, ov0, d0, nl;
    reg ff;
    reg [127:0] ex;
    // buffer bn: lace 0: nA lines in rows 2y, 2y+1; lace 1: nA lines of field 0 on rows 2y, nB lines of field 1 on rows 2y+1; everything else black
    task check_buf(input integer bn, input l, input integer nA, input integer nB, input [8*60-1:0] what);
        begin
            bad = 0;
            for (rr = 0; rr < 540; rr = rr + 1) begin
                ff = l ? rr[0] : 1'b0;
                nl = l ? (ff ? nB : nA) : nA;
                if (nl > 270) nl = 270;
                ex = (rr / 2 < nl) ? col(rr / 2, ff) : 128'd0;
                for (ww = 0; ww < WPR; ww = ww + 1) if (mem[(bn * 540 + rr) * WPR + ww] !== ex) begin
                    if (bad < 3) $display("  buffer %0d row %0d word %0d: %h, expected %h", bn, rr, ww, mem[(bn * 540 + rr) * WPR + ww], ex);
                    bad = bad + 1;
                end
            end
            if (bad != 0) begin errors = errors + 1; $display("FAIL %0s: %0d words wrong", what, bad); end
            else $display("ok   %0s", what);
        end
    endtask
    task check_cnt(input integer dones, input [8*60-1:0] what);
        begin
            if (overruns != ov0 || outside != 0 || fds - d0 != dones) begin errors = errors + 1; $display("FAIL %0s: overruns %0d, outside %0d, dones %0d (want %0d)", what, overruns - ov0, outside, fds - d0, dones); end
        end
    endtask
    // a pair into buffer bn: the field `first` first with nF lines, then the other with nS lines
    task pair(input integer bn, input first, input integer nF, input integer nS);
        begin
            wb_idx = bn; field(1'b1, first, nF); wb_idx = (bn + 1) % 3; settle;
            field(1'b1, ~first, nS); settle;
        end
    endtask
    integer bn;
    initial begin
        repeat (100) @(posedge sys_clk);
        ov0 = overruns; d0 = fds;
        // 1. no interlace
        for (bn = 0; bn < 3; bn = bn + 1) begin
            wb_idx = bn; field(1'b0, 1'b0, 270); settle;
            check_buf(bn, 1'b0, 270, 0, "no lace, 270 lines");
            wb_idx = bn; field(1'b0, 1'b0, 225); settle;
            check_buf(bn, 1'b0, 225, 0, "no lace, then 225 lines: rows 450.. black");
        end
        check_cnt(6, "no lace: dones, overruns, writes outside");
        // 2. interlaced pairs
        d0 = fds;
        pair(0, 1'b0, 270, 270); check_buf(0, 1'b1, 270, 270, "pair 270 + 270");
        pair(0, 1'b0, 225, 225); check_buf(0, 1'b1, 225, 225, "pair 225 + 225, even first, over 270 + 270");
        pair(1, 1'b0, 225, 224); check_buf(1, 1'b1, 225, 224, "pair 225 + 224, even first");
        pair(2, 1'b1, 224, 225); check_buf(2, 1'b1, 225, 224, "pair odd 224 first + even 225 (rows of the longer even field survive)");
        pair(0, 1'b0, 224, 225); check_buf(0, 1'b1, 224, 225, "pair even 224 + odd 225, even first");
        pair(1, 1'b1, 225, 224); check_buf(1, 1'b1, 224, 225, "pair odd 225 first + even 224");
        pair(2, 1'b1, 270, 270); pair(2, 1'b0, 100, 100); check_buf(2, 1'b1, 100, 100, "pair 100 + 100 after 270 + 270");
        check_cnt(8, "lace: dones, overruns, writes outside");
        // 3. empty frames
        d0 = fds;
        wb_idx = 2'd1; field(1'b0, 1'b0, 0); settle; check_buf(1, 1'b0, 0, 0, "a frame of 10 lines, none in the window: black");
        wb_idx = 2'd2; field(1'b0, 1'b0, 225); settle; wb_idx = 2'd2; field(1'b0, 1'b0, -10); settle; check_buf(2, 1'b0, 0, 0, "225 lines, then a frame without a line: black");
        check_cnt(3, "empty frames: dones, overruns, writes outside");
        // 4. back to back
        d0 = fds;
        wb_idx = 2'd0; field(1'b0, 1'b0, 270); settle;
        wb_idx = 2'd0; field(1'b0, 1'b0, 225); wb_idx = 2'd1; field(1'b0, 1'b0, 225); wb_idx = 2'd2; field(1'b0, 1'b0, 225); settle;
        check_buf(0, 1'b0, 225, 0, "back to back, buffer 0");
        check_buf(1, 1'b0, 225, 0, "back to back, buffer 1");
        check_buf(2, 1'b0, 225, 0, "back to back, buffer 2");
        check_cnt(4, "back to back: dones, overruns, writes outside");
        // 5. NTSC under load
        wb_idx = 2'd0; field(1'b0, 1'b0, 270); settle; wb_idx = 2'd1; field(1'b0, 1'b0, 270); settle; wb_idx = 2'd2; field(1'b0, 1'b0, 270); settle;
        slow = 1'b1;
        for (bn = 0; bn < 6; bn = bn + 1) begin wb_idx = bn % 3; field(1'b0, 1'b0, 231); end
        repeat (31000) @(posedge sys_clk);                   // the done of the frame before, inside its blanking
        d0 = fds; ov0 = overruns;
        for (bn = 0; bn < 9; bn = bn + 1) begin wb_idx = bn % 3; field(1'b0, 1'b0, 231); end
        slow = 1'b0; settle;
        check_buf(2, 1'b0, 231, 0, "NTSC under load, buffer 2");
        check_cnt(9, "NTSC under load: a done for every frame");
        if (errors == 0) $display("PASS tb_fbblack errors=0"); else $display("FAIL tb_fbblack errors=%0d", errors);
        $finish;
    end
endmodule
