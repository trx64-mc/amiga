// T270 S13: the frame writer of this tree (amiga_fb) and the frame writer before T270 D6-D10 (amiga_fb_old, the same file from git, module renamed) get the same non-interlaced
// stream (random pixels on every tick, a ce28 of one tick in two, the line a little shorter than the window so the padding path runs, several frames, buffers rotated by wb_idx)
// and a DDR2 side that takes a word on a random clock. The (address, data) writes must be the same words in the same order, and the frame, field and lost-line counts equal.
// -DA1200: the A1200's copy (crop window registers, 8 bit channels), two windows.
`timescale 1ns / 1ps
module tb_fbeq;
    reg sys_clk = 1'b0, ui_clk = 1'b0;
    always #5 sys_clk = ~sys_clk;
    always #3 ui_clk = ~ui_clk;
    reg hblank = 1'b1, vblank = 1'b1, ce28 = 1'b0;
    reg [1:0] wb_idx = 2'd0;
    reg [7:0] r8 = 8'd0, g8 = 8'd0, b8 = 8'd0;
    always @(posedge sys_clk) ce28 <= ~ce28;
    reg [31:0] lf = 32'h1234ABCD;
    reg rnd = 1'b0;
    always @(posedge ui_clk) begin lf <= {lf[30:0], lf[31] ^ lf[21] ^ lf[1] ^ lf[0]}; rnd <= lf[3] | lf[7]; end
    reg [8:0] sx = 9'd36; reg [7:0] sy = 8'd10; reg [6:0] cw = 7'd90; reg [8:0] ln_n = 9'd270;
    wire fs_n, fd_n, ft_n, fs_o, fd_o, ft_o, av_n, av_o, q_n, q_o;
    wire [26:0] aa_n, aa_o; wire [127:0] ad_n, ad_o; wire [15:0] fr_n, fr_o, ov_n, ov_o;
    wire rdy_n = av_n & rnd, rdy_o = av_o & rnd;
`ifdef A1200
    localparam [26:0] W0 = 27'h2000000, BW = 27'h100000;
    amiga_fb #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dn (.skip_x(sx), .skip_y(sy), .cols_w(cw), .lines(ln_n),
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(ce28), .r(r8), .g(g8), .b(b8), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(1'b0), .field1(1'b0),
        .enable(1'b1), .quiet(q_n), .wb_idx(wb_idx), .frame_start_tgl(fs_n), .frame_done_tgl(fd_n), .field_tgl(ft_n), .frames(fr_n), .overruns(ov_n),
        /*T270 D12, D13*/ .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(), .ui_clk(ui_clk), .ui_rst(1'b0), .a_valid(av_n), .a_addr(aa_n), .a_data(ad_n), .a_ready(rdy_n));
    amiga_fb_old #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dold (.skip_x(sx), .skip_y(sy), .cols_w(cw), .lines(ln_n),
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(ce28), .r(r8), .g(g8), .b(b8), .hblank(hblank), .vblank(vblank), .lace(1'b0), .field1(1'b0),
        .enable(1'b1), .quiet(q_o), .wb_idx(wb_idx), .frame_start_tgl(fs_o), .frame_done_tgl(fd_o), .field_tgl(ft_o), .frames(fr_o), .overruns(ov_o),
        .ui_clk(ui_clk), .ui_rst(1'b0), .a_valid(av_o), .a_addr(aa_o), .a_data(ad_o), .a_ready(rdy_o));
`else
    localparam [26:0] W0 = 27'd0, BW = 27'h80000;
    amiga_fb #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dn (
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(ce28), .r(r8[3:0]), .g(g8[3:0]), .b(b8[3:0]), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(1'b0), .field1(1'b0),
        .enable(1'b1), .quiet(q_n), .wb_idx(wb_idx), .frame_start_tgl(fs_n), .frame_done_tgl(fd_n), .field_tgl(ft_n), .frames(fr_n), .overruns(ov_n),
        /*T270 D12, D13*/ .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(), .ui_clk(ui_clk), .ui_rst(1'b0), .a_valid(av_n), .a_addr(aa_n), .a_data(ad_n), .a_ready(rdy_n));
    amiga_fb_old #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dold (
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(ce28), .r(r8[3:0]), .g(g8[3:0]), .b(b8[3:0]), .hblank(hblank), .vblank(vblank), .lace(1'b0), .field1(1'b0),
        .enable(1'b1), .quiet(q_o), .wb_idx(wb_idx), .frame_start_tgl(fs_o), .frame_done_tgl(fd_o), .field_tgl(ft_o), .frames(fr_o), .overruns(ov_o),
        .ui_clk(ui_clk), .ui_rst(1'b0), .a_valid(av_o), .a_addr(aa_o), .a_data(ad_o), .a_ready(rdy_o));
`endif
    // the write streams
    reg [26:0]  qa_n [0:399999], qa_o [0:399999];
    reg [127:0] qd_n [0:399999], qd_o [0:399999];
    integer nn = 0, no = 0, k, bad = 0, firstbad = -1;
    always @(posedge ui_clk) begin
        if (av_n && rdy_n) begin qa_n[nn] = aa_n; qd_n[nn] = ad_n; nn = nn + 1; end
        if (av_o && rdy_o) begin qa_o[no] = aa_o; qd_o[no] = ad_o; no = no + 1; end
    end
    integer ts_n = 0, td_n = 0, tf_n = 0, ts_o = 0, td_o = 0, tf_o = 0;
    reg fs_nq = 0, fd_nq = 0, ft_nq = 0, fs_oq = 0, fd_oq = 0, ft_oq = 0;
    always @(posedge sys_clk) begin
        fs_nq <= fs_n; fd_nq <= fd_n; ft_nq <= ft_n; fs_oq <= fs_o; fd_oq <= fd_o; ft_oq <= ft_o;
        if (fs_n != fs_nq) ts_n = ts_n + 1; if (fd_n != fd_nq) td_n = td_n + 1; if (ft_n != ft_nq) tf_n = tf_n + 1;
        if (fs_o != fs_oq) ts_o = ts_o + 1; if (fd_o != fd_oq) td_o = td_o + 1; if (ft_o != ft_oq) tf_o = tf_o + 1;
    end
    task tk; begin @(posedge sys_clk); #1; while (!ce28) begin @(posedge sys_clk); #1; end end endtask     // one ce28 tick
    // one frame: 20 blank lines, 285 lines of 1600 ticks (act active ticks), random pixels
    task frame(input integer act, input integer nl);
        integer ln, t;
        begin
            vblank = 1'b1; hblank = 1'b1;
            repeat (20 * 1600) tk;
            vblank = 1'b0;
            repeat (100) tk;
            for (ln = 0; ln < nl; ln = ln + 1) begin
                hblank = 1'b0;
                for (t = 0; t < act; t = t + 1) begin
                    r8 = lf[7:0]; g8 = lf[15:8]; b8 = lf[23:16];
                    tk;
                end
                hblank = 1'b1;
                repeat (1600 - act) tk;
            end
            vblank = 1'b1;
            repeat (1500) tk;
        end
    endtask
    initial begin
        repeat (100) @(posedge sys_clk);
        wb_idx = 2'd0; frame(1500, 285);
        wb_idx = 2'd1; frame(1560, 285);
`ifdef A1200
        wb_idx = 2'd2; sx = 9'd56; sy = 8'd8; cw = 7'd60; ln_n = 9'd100; frame(1500, 285);
        wb_idx = 2'd0; sx = 9'd20; sy = 8'd15; cw = 7'd90; ln_n = 9'd270; frame(1500, 285);      // sy 15: the window's 270 lines are all there (a shorter frame gets the bottom fill, which the old file does not write)
`else
        wb_idx = 2'd2; frame(1500, 285);
        wb_idx = 2'd0; frame(1540, 285);
`endif
        repeat (20000) @(posedge sys_clk);
        if (nn != no) begin bad = bad + 1; $display("FAIL the streams differ in length: new %0d old %0d writes", nn, no); end
        for (k = 0; k < (nn < no ? nn : no); k = k + 1)
            if (qa_n[k] !== qa_o[k] || qd_n[k] !== qd_o[k]) begin bad = bad + 1; if (firstbad < 0) firstbad = k; end
        if (firstbad >= 0) $display("FAIL first different write: #%0d new %h %h old %h %h", firstbad, qa_n[firstbad], qd_n[firstbad], qa_o[firstbad], qd_o[firstbad]);
        if (ts_n != ts_o || td_n != td_o || tf_n != tf_o || fr_n != fr_o || ov_n != ov_o) begin bad = bad + 1; $display("FAIL toggles start %0d/%0d done %0d/%0d field %0d/%0d frames %0d/%0d overruns %0d/%0d (new/old)", ts_n, ts_o, td_n, td_o, tf_n, tf_o, fr_n, fr_o, ov_n, ov_o); end
        if (nn == 0) begin bad = bad + 1; $display("FAIL no write at all"); end
        if (bad == 0) $display("PASS tb_fbeq: %0d writes equal (address and data, in order), start %0d done %0d field %0d frames %0d overruns %0d, errors=0", nn, ts_n, td_n, tf_n, fr_n, ov_n);
        else $display("FAIL tb_fbeq errors=%0d", bad);
        $finish;
    end
endmodule
