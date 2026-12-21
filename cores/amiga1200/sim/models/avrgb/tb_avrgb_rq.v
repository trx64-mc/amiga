// T259 D29 item 4, D30 S15: av_rgb's fetch requests and raster, alone (no pix_layer, no DDR2): the host menu's register set, then a game's, in the
// order the board writes them (coreapp/src/video.cc write_set: PX_CTRL off, PX_FRONT, PX_SIZE, PX_STRIDE, PX_CTRL on; then PX_BACK per frame
// through the ring of buffers). Every request is checked: its bytes lie inside [shown buffer, + c_h x stride) and inside the row's
// width, n is the row's words (8 pixels a word in format 1, 4 in format 2); requests per frame = rows shown (f_rows = the rows the vertical rule gives);
// the raster: lines per frame, the line's length (HT4 by vmode and standard), the broad vsync lines (3 / 6), the window's width (1440 sys_clk).
// +std=0|1|2 (r_std; 0 = the core's raster as measured), +vm=0..3 (System Mode), +col=0|1|2 (r_col, T259 D32 S18: the colour system 0 Auto / 1 NTSC / 2 PAL: av_port's
// standard (g_port.port.pal, PORT 1 only) must be NTSC for col 1, PAL for col 2 and for col 0 the old rule (60 Hz raster or vmode 3: NTSC, else PAL), on every line once the game's set is on). The game's values (default: the Apple IIe's) by plusargs:
// +w +h +stride (bytes) +fmt (1 RGB565, 2 32 bit) +front (hex byte address of buffer 0) +bstride (hex, bytes between buffers) +nbuf
// +mhz (the machine's frame rate in millihertz: PX_BACK is written once per frame at that rate, 0 = the old drifting phase) +menu=0 (skip the host menu phase).
// Parameters (iverilog -P): tb.PORT, tb.AW, tb.FMT2 as the core's hdmi_out instantiates av_rgb.
`timescale 1ns/1ps
module tb;
    parameter PORT = 1, AW = 7, FMT2 = 0;
    integer std_v, vm_v, col_v, g_w, g_h, g_stride, g_fmt, g_nbuf, g_mhz, g_menu;
    reg [31:0] g_front, g_bstride;
    reg cpu_clk = 0, clk = 0, ui_clk = 0;
    always #5 cpu_clk = ~cpu_clk;
    always #15.8 clk = ~clk;
    always #2.5 ui_clk = ~ui_clk;
    reg [1:0] r_mode = 2'd1, r_std = 2'd0, r_col = 2'd0;
    reg [6:0] r_ctrl = 7'd0;
    reg [15:0] r_w = 960, r_h = 540, r_stride = 1920;
    reg [31:0] r_front = 32'h00400000, r_back = 32'h00800000;
    reg cfg_tgl = 0, front_tgl = 0, back_tgl = 0;
    reg [8:0] pix_y = 0;
    reg [1:0] vmode = 0;
    wire a_rq_tgl; wire [26:4] a_rq_addr; wire [15:0] a_rq_stride; wire [7:0] a_rq_n; wire a_rq_two, a_rq_pair;
    reg a_done_tgl = 0;
    wire [7:0] r_o, g_o, b_o; wire syn_n, fb, x_hs, x_cs, x_de, x_v60; wire [23:0] x_rgb;
    av_rgb #(.PORT(PORT), .AW(AW), .FMT2(FMT2)) dut (.cpu_clk(cpu_clk), .r_mode(r_mode), .r_std(r_std), .r_col(r_col), .r_ctrl(r_ctrl), .r_w(r_w), .r_h(r_h), .r_stride(r_stride),
        .r_front(r_front), .r_back(r_back), .cfg_tgl(cfg_tgl), .front_tgl(front_tgl), .back_tgl(back_tgl), .pix_y(pix_y), .vmode(vmode),
        .a_rq_tgl(a_rq_tgl), .a_rq_addr(a_rq_addr), .a_rq_stride(a_rq_stride), .a_rq_n(a_rq_n), .a_rq_two(a_rq_two), .a_rq_pair(a_rq_pair),
        .a_done_tgl(a_done_tgl), .ui_clk(ui_clk), .a_we_a(1'b0), .a_we_b(1'b0), .a_wa(9'd0), .a_wd(128'd0),
        .clk(clk), .r_o(r_o), .g_o(g_o), .b_o(b_o), .syn_n(syn_n), .fb(fb), .x_hs(x_hs), .x_cs(x_cs), .x_de(x_de), .x_v60(x_v60), .x_rgb(x_rgb));

    // the fetcher's answer: done 200 ns after a request
    reg q_d = 0;
    always @(a_rq_tgl) begin #200 a_done_tgl <= ~a_done_tgl; end

    // the core's raster for pix_y (std 0): the host's PAL 312 x 2016 while the menu is shown, the Apple's 263 x 2080 after
    reg apple = 0;
    integer pyc = 0;
    always @(posedge clk) begin
        pyc <= pyc + 1;
        if (pyc >= (apple ? 2079 : 2015)) begin pyc <= 0; pix_y <= (pix_y >= (apple ? 262 : 311)) ? 9'd0 : pix_y + 9'd1; end
    end

    // register writes as the board's (one commit per word, ~100 ns apart)
    task wr_cfg; begin cfg_tgl <= ~cfg_tgl; #100; end endtask
    task wr_front(input [31:0] a); begin r_front <= a; #1 front_tgl <= ~front_tgl; #100; end endtask
    task wr_back(input [31:0] a);  begin r_back <= a;  #1 back_tgl <= ~back_tgl;  #100; end endtask

    // ---- the checks
    integer errs = 0, rqn = 0, frames = 0, rq_total = 0, rows_exp = 0;
    reg [31:0] lo, hi, a1, a2, bytes;
    reg [31:0] shown_lo;          // the buffer the app has named (the board's buffer ring), apple phase only
    integer ch_true, stride_true, wn_true;
    reg check_on = 0, arm = 0, in_menu = 0;
    integer menu_rq = 0;                                  // requests while the host menu (960 x 540) is set: 0 = the menu is not shown (n_fits, AW)
    always @(a_rq_tgl) if (in_menu) menu_rq = menu_rq + 1;
    reg [8:0] rows_prev = 0;
    reg f_en_p = 0;
    always @(posedge clk) f_en_p <= dut.f_en;
    reg [31:0] bufs [0:7];
    integer ln_cnt = 0, lns = 0, hcnt0 = 0, vs_lines = 0, win_cnt = 0, rast_err = 0, exp_ht = 0, exp_rows = 0, exp_n = 0, rows_chk = 0;
    integer i, ok_buf;
    always @(posedge clk) if (dut.hc == 12'd1 && dut.ly == 9'd3) begin
        if (arm) begin check_on = 1; arm = 0; frames = 0; end   // the first frame latched after the app's last write
        if (check_on && frames > 0 && rqn != rows_prev && f_en_p) begin
            errs = errs + 1; $display("FAIL requests per frame: %0d, rows %0d", rqn, dut.f_rows);
        end
        rqn = 0; frames = frames + 1; rows_prev = dut.f_rows;
    end
    always @(a_rq_tgl) if (check_on) begin
        rq_total = rq_total + 1;
        a1 = {a_rq_addr, 4'd0};
        a2 = a1 + (a_rq_two ? a_rq_stride : 0);
        bytes = {a_rq_n, 4'd0};
        lo = {dut.f_show, 4'd0};
        hi = lo + ch_true * stride_true;
        if (a1 < lo || a2 + bytes > hi) begin
            errs = errs + 1;
            if (errs < 12) $display("FAIL request %0d (frame %0d, ly %0d, show %h): first line %0d, last line %0d of %0d, addr %h two %0d n %0d stride %0d -> read to %h, window end %h",
                rqn, frames, dut.ly, lo, (a1 - lo) / stride_true, (a2 - lo) / stride_true, ch_true, a1, a_rq_two, a_rq_n, a_rq_stride, a2 + bytes, hi);
        end
        if (bytes > stride_true || a_rq_stride != stride_true) begin
            errs = errs + 1; if (errs < 12) $display("FAIL request %0d: n*16 %0d vs stride %0d / %0d", rqn, bytes, stride_true, a_rq_stride);
        end
        ok_buf = 0; for (i = 0; i < g_nbuf; i = i + 1) if (lo == bufs[i]) ok_buf = 1;
        if (!ok_buf) begin errs = errs + 1; if (errs < 12) $display("FAIL request %0d: f_show %h is not one of the game's buffers", rqn, lo); end
        if (apple && a_rq_n != exp_n) begin errs = errs + 1; if (errs < 12) $display("FAIL request %0d: n %0d, expected %0d words (w %0d, fmt %0d)", rqn, a_rq_n, exp_n, g_w, g_fmt); end
        rqn = rqn + 1;
    end

    // the raster, from the DUT's counters: the line's length, the lines of a frame, the broad lines, the window's width (checked once the game's set is on)
    integer expect_ht, expect_lt, col_err = 0, col_chk = 0, exp_ntsc;
    reg [11:0] hc_d = 0;
    always @(posedge clk) begin
        hc_d <= dut.hc;
        if (dut.hc == 12'd0 && hc_d != 12'd0) begin
            expect_ht = dut.s60 ? ((vm_v == 0) ? 2004 : (vm_v == 3) ? 2007 : 2080) : ((vm_v == 1) ? 2094 : (vm_v == 2) ? 2097 : 2016);
            expect_lt = dut.s60 ? 263 : 312;
            exp_ntsc = (col_v == 1) ? 1 : (col_v == 2) ? 0 : (dut.s60 || vm_v == 3) ? 1 : 0;
            if (check_on) begin
                col_chk = col_chk + 1;
                if (dut.g_port.port.pal !== (exp_ntsc ? 1'b0 : 1'b1)) begin col_err = col_err + 1; if (col_err < 6) $display("FAIL colour system: av_port pal %0d, expected %0d (col %0d, s60 %0d, vm %0d)", dut.g_port.port.pal, !exp_ntsc, col_v, dut.s60, vm_v); end
            end
            if (check_on) begin
                if (hcnt0 != expect_ht) begin rast_err = rast_err + 1; if (rast_err < 6) $display("FAIL line %0d long (s60 %0d vm %0d), expected %0d", hcnt0, dut.s60, vm_v, expect_ht); end
            end
            hcnt0 = 1;
        end else hcnt0 = hcnt0 + 1;
        if (dut.hc == 12'd0 && hc_d != 12'd0) begin
            if (dut.ly == 9'd0) begin
                if (check_on && lns != 0 && lns != expect_lt) begin rast_err = rast_err + 1; $display("FAIL %0d lines a frame, expected %0d", lns, expect_lt); end
                if (check_on && lns != 0 && vs_lines != (dut.s60 ? 6 : 3)) begin rast_err = rast_err + 1; $display("FAIL %0d broad vsync lines, expected %0d", vs_lines, dut.s60 ? 6 : 3); end
                lns = 0; vs_lines = 0;
            end
            lns = lns + 1;
            if (dut.vs_l) vs_lines = vs_lines + 1;
        end
        if (dut.h_on) win_cnt = win_cnt + 1;
        else if (win_cnt != 0) begin
            if (check_on && win_cnt != 1440) begin rast_err = rast_err + 1; if (rast_err < 6) $display("FAIL window %0d sys_clk wide, expected 1440", win_cnt); end
            win_cnt = 0;
        end
    end

    integer k, fr;
    initial begin
        if (!$value$plusargs("std=%d", std_v)) std_v = 0;
        if (!$value$plusargs("vm=%d", vm_v)) vm_v = 0;
        if (!$value$plusargs("col=%d", col_v)) col_v = 0;
        r_std = std_v; vmode = vm_v; r_col = col_v;
        if (!$value$plusargs("w=%d", g_w)) g_w = 560;
        if (!$value$plusargs("h=%d", g_h)) g_h = 384;
        if (!$value$plusargs("stride=%d", g_stride)) g_stride = 1120;
        if (!$value$plusargs("fmt=%d", g_fmt)) g_fmt = 1;
        if (!$value$plusargs("front=%h", g_front)) g_front = 32'h01D00000;
        if (!$value$plusargs("bstride=%h", g_bstride)) g_bstride = 32'h00100000;
        if (!$value$plusargs("nbuf=%d", g_nbuf)) g_nbuf = 4;
        if (!$value$plusargs("mhz=%d", g_mhz)) g_mhz = 0;
        if (!$value$plusargs("menu=%d", g_menu)) g_menu = 1;
        for (i = 0; i < 8; i = i + 1) bufs[i] = g_front + i * g_bstride;
        ch_true = g_h; stride_true = g_stride;
        exp_n = (g_fmt == 2) ? (g_w + 3) / 4 : (g_w + 7) / 8;
        #1000;
        // the host menu: 960 x 540 RGB565, front / back
        if (g_menu) begin
        r_ctrl = 7'h03; wr_cfg; r_w = 960; r_h = 540; r_stride = 1920; wr_cfg;
        r_front = 32'h00400000; r_back = 32'h00800000; wr_front(32'h00400000);
        in_menu = 1;
        repeat (3) begin @(posedge clk); while (!(dut.hc == 12'd5 && dut.ly == 9'd30)) @(posedge clk); end
        in_menu = 0;
        $display("menu: std %0d vmode %0d: f_rows %0d f_two %0d, s60 %0d, %0d requests", std_v, vm_v, dut.f_rows, dut.f_two, dut.s60, menu_rq);
        if (menu_rq == 0) begin errs = errs + 1; $display("FAIL the host menu (960 x 540) is not shown: no request (f_en %0d, AW %0d)", dut.f_en, AW); end
        end
        // the app's start (video.cc write_set): PX_CTRL off, KEY, FRONT = buffer 0, SIZE, STRIDE, POS, GALPHA, OSIZE, CTRL on
        apple = 1;
        r_ctrl = 7'h00 | (g_fmt << 1); wr_cfg;
        wr_cfg;                                           // PX_KEY
        wr_front(bufs[0]);
        r_w = g_w; r_h = g_h; wr_cfg;                     // PX_SIZE
        r_stride = g_stride; wr_cfg;                      // PX_STRIDE
        wr_cfg; wr_cfg; wr_cfg;                           // POS, GALPHA, OSIZE
        r_ctrl = 7'h21 | (g_fmt << 1); wr_cfg;            // CTRL on
        arm = 1;
        // the ring: PX_BACK per frame, buffer 1, 2, 3, 0 ... at a phase that drifts across the frame
        for (fr = 0; fr < 7; fr = fr + 1) begin
            if (g_mhz != 0) #(1000000000000.0 / g_mhz);   // the machine's rate (ns per frame)
            else #(21000000 + fr * 1300000);              // a drifting phase across the frame
            wr_back(bufs[(fr + 1) % g_nbuf]);
        end
        #(2 * 20000000);
        errs = errs + rast_err + col_err;
        if (col_chk < 100) begin errs = errs + 1; $display("FAIL colour system checked on %0d lines only", col_chk); end
        if (rq_total == 0) begin errs = errs + 1; $display("FAIL no request at all: the picture is not shown (f_en %0d)", dut.f_en); end
        $display("%s std %0d vmode %0d col %0d: %0d requests, %0d frames, %0d errors (w %0d h %0d fmt %0d, f_rows %0d, s60 %0d, pal %0d on %0d lines)", errs ? "FAIL" : "PASS", std_v, vm_v, col_v, rq_total, frames, errs, g_w, g_h, g_fmt, dut.f_rows, dut.s60, dut.g_port.port.pal, col_chk);
        $finish;
    end
endmodule
