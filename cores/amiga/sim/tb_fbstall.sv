// The Amiga frame writer (amiga_fb.v, A500; -DA1200 the A1200's copy) with a DDR2 side that stalls: the real module, a synthetic non-interlaced / interlaced
// stream (the real window geometry, 1600 ticks a line), ui_clk 3 ns against sys_clk 10 ns (about the board's ratio), a_ready held low in bursts as mig_arb does behind
// the Amiga's c_ port, the drive and an urgent video / A/V fetch. Board 2026-12-03: lines of an older frame in the picture; a line handed over while the ui side was
// busy was missed and acknowledged. Checked: a stall of two line times loses no line (every row written exactly once, overruns 0, one done per frame), laced and
// not laced; a stall of 6 line times loses lines, every one of them is counted in `overruns` and nothing is written twice (the counter holds only real losses).
`timescale 1ns / 1ps
module tb_fbstall;
    reg sys_clk = 1'b0, ui_clk = 1'b0;
    always #5 sys_clk = ~sys_clk;
    always #1.5 ui_clk = ~ui_clk;
    reg hblank = 1'b1, vblank = 1'b1, lace = 1'b0, field1 = 1'b0;
    reg [3:0] r = 4'd0, g = 4'd0, b = 4'd0;
    reg [1:0] wb_idx = 2'd0;
    wire fstart, fdone, ftgl, a_valid, quiet;
    wire [26:0] a_addr;
    wire [127:0] a_data;
    wire [15:0] overruns;
    reg stall = 1'b0;
    wire a_ready = a_valid & ~stall;
`ifdef A1200
    localparam RW = 1440, BW = 27'h100000, W0 = 27'h2000000;     // 16-bit words a row, a buffer; buffer 0
    wire [7:0] r8 = {r, r}, g8 = {g, g}, b8 = {b, b};
    amiga_fb #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dut (.skip_x(9'd36), .skip_y(8'd10), .cols_w(7'd90), .lines(9'd270),
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(1'b1), .r(r8), .g(g8), .b(b8), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
`else
    localparam RW = 720, BW = 27'h80000, W0 = 27'd0;
    amiga_fb #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dut (
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(1'b1), .r(r), .g(g), .b(b), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
`endif
        .enable(1'b1), .quiet(quiet), .wb_idx(wb_idx), .frame_start_tgl(fstart), .frame_done_tgl(fdone), .field_tgl(ftgl), .frames(), .overruns(overruns),
        /*T270 D12, D13*/ .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(), .ui_clk(ui_clk), .ui_rst(1'b0), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_ready(a_ready));
    // row store: word 0 of every row of the three buffers and how often the row was written
    reg [31:0] pix0 [0:3*540-1];
    integer    wcnt [0:3*540-1];
    integer i;
    initial for (i = 0; i < 3 * 540; i = i + 1) begin pix0[i] = 32'd0; wcnt[i] = 0; end
    wire [26:0] off = a_addr - W0;
    wire [26:0] bufw = off % BW;
    wire [1:0]  bufn = off / BW;
    // every word of every row is checked as it is written: all pixels of the word are the value of the line the row belongs to (the stream is one colour a line)
    reg wlace = 1'b0;
    integer wrongw = 0, wrongw0 = 0;
    wire [26:0] rowi = bufw / RW;
`ifdef A1200
    wire [127:0] expw = {4{col(rowi / 2, wlace & rowi[0])}};
`else
    wire [31:0] ev = col(rowi / 2, wlace & rowi[0]);
    wire [127:0] expw = {8{ev[15:0]}};
`endif
    always @(posedge ui_clk) if (a_valid && a_ready && a_data !== expw && !(a_data === 128'd0 && wlace && rowi == 539)) wrongw = wrongw + 1;      // row 539 of a woven pair is written black by the even field's bottom fill, then with its line
    always @(posedge ui_clk) if (a_valid && a_ready && (bufw % RW) == 0) begin
`ifdef A1200
        pix0[bufn * 540 + bufw / RW] <= a_data[31:0];
`else
        pix0[bufn * 540 + bufw / RW] <= {16'd0, a_data[15:0]};
`endif
        wcnt[bufn * 540 + bufw / RW] <= wcnt[bufn * 540 + bufw / RW] + 1;
    end
    integer fds = 0; reg fd_q = 1'b0;
    always @(posedge sys_clk) begin if (fdone !== fd_q) begin fds = fds + 1; fd_q = fdone; end end
    // the value the writer stores for line y of field f: the line index in r/g, the field in b
    function [31:0] col(input integer y, input f);
        reg [3:0] cr, cg, cb;
        begin
            cr = y[3:0]; cg = y[7:4]; cb = {3'b100, f};
`ifdef A1200
            col = {8'h00, cr, cr, cg, cg, cb, cb};
`else
            col = {16'd0, cr, cr[3], cg, cg[3:2], cb, cb[3]};
`endif
        end
    endfunction
    task field(input l, input f);
        integer ln;
        reg [7:0] yy;
        begin
            lace = l; field1 = f; vblank = 1'b1; hblank = 1'b1;
            repeat (20 * 1600) @(posedge sys_clk);
            vblank = 1'b0;
            repeat (100) @(posedge sys_clk);
            for (ln = 0; ln < 285; ln = ln + 1) begin
                hblank = 1'b0;
                yy = ln - 10; r = yy[3:0]; g = yy[7:4]; b = {3'b100, f};
                repeat (1560) @(posedge sys_clk);
                hblank = 1'b1;
                repeat (40) @(posedge sys_clk);
            end
            vblank = 1'b1;
        end
    endtask
    task settle; repeat (6000) @(posedge sys_clk); endtask
    // a burst of stall that starts at line `at` of the field and lasts `lines` line times
    task burst(input integer at, input integer lines);
        begin
            repeat (at * 1600 + 20 * 1600 + 100) @(posedge sys_clk);
            stall = 1'b1;
            repeat (lines * 1600) @(posedge sys_clk);
            stall = 1'b0;
        end
    endtask
    integer errors = 0, bn, rr, miss, dbl, ov0, f0;
    // count the rows of buffer bn: lines never written, written more than once, wrong
    task count(input integer bn, input woven, output integer missing, output integer twice, output integer wrong);
        integer rr; reg ff;
        begin
            missing = 0; twice = 0; wrong = 0;
            for (rr = 0; rr < 540; rr = rr + 1) begin
                ff = woven ? rr[0] : 1'b0;
                if (wcnt[bn * 540 + rr] == 0) missing = missing + 1;
                else begin
                    if (wcnt[bn * 540 + rr] > 1) twice = twice + 1;
                    if (pix0[bn * 540 + rr] !== col(rr / 2, ff)) wrong = wrong + 1;
                end
            end
        end
    endtask
    integer m, t2, w;
    initial begin
        repeat (100) @(posedge sys_clk);
        // 1. no interlace, a stall of 2.5 lines in the middle of the frame
        wb_idx = 2'd0; ov0 = overruns; f0 = fds;
        fork field(1'b0, 1'b0); burst(100, 2); join   // 2 whole lines
        settle;
        count(0, 1'b0, m, t2, w);
        $display("non-lace, stall of 2 lines: rows missing %0d, written twice %0d, wrong %0d, overruns %0d, dones %0d", m, t2, w, overruns - ov0, fds - f0);
        if (m != 0 || t2 != 0 || w != 0 || overruns != ov0 || fds - f0 != 1) begin errors = errors + 1; $display("FAIL non-lace stall of 2 lines"); end
        // 2. the same with a stall of 2 lines, half a line later (three lines wait: the limit of the queue)
        wb_idx = 2'd1; ov0 = overruns; f0 = fds;
        fork field(1'b0, 1'b0); begin repeat (100 * 1600 + 20 * 1600 + 900) @(posedge sys_clk); stall = 1'b1; repeat (3300) @(posedge sys_clk); stall = 1'b0; end join
        settle;
        count(1, 1'b0, m, t2, w);
        $display("non-lace, stall of 2 lines, half a line later: rows missing %0d, written twice %0d, wrong %0d, overruns %0d", m, t2, w, overruns - ov0);
        if (m != 0 || t2 != 0 || w != 0 || overruns != ov0) begin errors = errors + 1; $display("FAIL non-lace stall of 2 lines, half a line later"); end
        wlace = 1'b1;
        // 3. interlace: both fields, a stall of 2 lines in each. T270 D11: one pair into buffer 0 first (spr is tied low: no block holds a sprite pixel,
        // so no row is corrected and every row is written once)
        wrongw0 = wrongw; wb_idx = 2'd0; field(1'b1, 1'b0); settle; field(1'b1, 1'b1); settle; wrongw = wrongw0;
        wb_idx = 2'd2; ov0 = overruns; f0 = fds;
        fork field(1'b1, 1'b0); burst(60, 2); join
        settle;
        fork field(1'b1, 1'b1); burst(180, 2); join
        settle;
        count(2, 1'b1, m, t2, w);
        $display("lace, a stall of 2 lines in each field: rows missing %0d, written twice %0d, wrong %0d, overruns %0d, dones %0d", m, t2, w, overruns - ov0, fds - f0);
        if (m != 0 || t2 != 1 || wcnt[2 * 540 + 539] != 2 || w != 0 || overruns != ov0 || fds - f0 != 1) begin errors = errors + 1; $display("FAIL lace stall of 2 lines"); end      // t2 = 1: row 539 (the bottom fill)
        wlace = 1'b0;
        // 4. a stall of 6 lines: lines are lost; every loss is counted, nothing is written twice, the lines around it are right
        for (i = 0; i < 3 * 540; i = i + 1) begin wcnt[i] = 0; pix0[i] = 32'd0; end
        wb_idx = 2'd0; ov0 = overruns;
        fork field(1'b0, 1'b0); burst(100, 6); join
        settle;
        count(0, 1'b0, m, t2, w);
        $display("non-lace, stall of 6 lines: rows missing %0d (= 2 x lines lost), overruns %0d, written twice %0d, wrong %0d", m, overruns - ov0, t2, w);
        if (m != 2 * (overruns - ov0) || (overruns - ov0) == 0 || t2 != 0 || w != 0) begin errors = errors + 1; $display("FAIL stall of 6 lines: lost lines are not exactly the counted ones"); end
        if (wrongw != 0) begin errors = errors + 1; $display("FAIL %0d words written with a wrong pixel", wrongw); end
        if (errors == 0) $display("PASS tb_fbstall errors=0"); else $display("FAIL tb_fbstall errors=%0d", errors);
        $finish;
    end
endmodule
