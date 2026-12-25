// The frame writer in its loop (T364 S1, S2): amiga_fb.v, amiga_eport.v and amiga_regs.v of one core, the application's flip (polls FRAME_SEQ, reads FB_LATEST, writes PX_BACK) and a layer that
// flips at 50 or 60 Hz, all at the board's clocks. The machine's raster changes its mode at random: heights, NTSC, interlace pairs, a held parity, doubled modes, frames without a line,
// crop windows, video off, resets in mid-frame. Every pixel names its frame, line and column.
//   +profile: the DDR2 port. 0 = a word a clock; 1 = the board (LOAD 3 of fbload: 6 clocks a word on average, pauses of 5 us); 2 = slower than any load measured there (9 clocks a word, pauses to
//   25 us: the black rows of an NTSC frame after a PAL one take 1.8 ms, longer than the vertical blanking); 3 = an overload that lasts (16 clocks a word: no frame can be written in time)
// Red: a reported buffer that is not one whole frame, a write to a buffer that is shown, committed or the newest complete one, a picture that stops, a buffer that is not shown at the end.
`timescale 1ps/1ps
module tb_fb;
`ifdef A1200
    localparam P32 = 1; localparam [26:0] FBW = 27'h2000000; localparam BL = 20; localparam [31:0] FBB = 32'h04000000;
`else
    localparam P32 = 0; localparam [26:0] FBW = 27'h0E80000; localparam BL = 19; localparam [31:0] FBB = 32'h01D00000;
`endif
    localparam WPR = P32 ? 180 : 90;
    integer profile = 1, nseg = 40, seed = 1, hz = 50;
    reg sys = 0, ui = 0, cpu = 0;
    always #15859 sys = ~sys;
    always #6667 ui = ~ui;
    always #10000 cpu = ~cpu;
    integer errors = 0;
    task err(input [1023:0] m); begin errors = errors + 1; if (errors < 12) $display("%0t us: ERROR %0s", $time / 1000000, m); end endtask

    // ---- the raster
    reg ce = 0; reg [3:0] ced = 0;
    always @(posedge sys) begin ced <= ced == 9 ? 0 : ced + 1; ce <= ced != 9 && ($urandom_range(0, 199) != 0); end
    integer mode = 0, len = 1816, hbl = 308, vbl = 26, tot = 313, seg_left = 1, segs = 0;
    reg lace = 0, f1 = 0, dbl = 0, en = 1, rst = 1, last_seg = 0;
    reg [9:0] dx = 0, dy = 0, dt = 0;
    integer h = 0, v = 0, fid = 0;
    reg [34:0] win_b = {1'b0, 10'd270, 7'd90, 8'd10, 9'd36};
    wire [34:0] r_win; wire r_wt; reg [2:0] ws = 0;
    always @(posedge sys) begin ws <= {ws[1:0], r_wt}; if (ws[2] ^ ws[1]) win_b <= r_win; end
    // what a frame is, by its number
    reg d_dbl [0:4095], d_lace [0:4095], d_f1 [0:4095], d_ok [0:4095]; integer d_x [0:4095], d_y [0:4095], d_n [0:4095], d_c [0:4095], d_top [0:4095], d_px [0:4095];
    function [11:0] pv(input integer f, input integer l, input integer p);
        case (p & 3) 0: pv = f[11:0]; 1: pv = {2'b10, l[9:0]}; 2: pv = {1'b1, p[10:0]}; default: pv = {f[3:0], l[3:0], p[5:2]}; endcase
    endfunction
    integer rs_at = 0, frames_seen = 0;
    task new_mode; begin
        segs = segs + 1; if (segs >= nseg) last_seg = 1;
        mode = last_seg ? 0 : $urandom_range(0, 9); seg_left = last_seg ? 12 : $urandom_range(1, 7);
        lace = 0; dbl = 0; en = 1; len = 1816; hbl = 308; vbl = 26; tot = 313;
        case (mode)
        1: begin tot = 263; vbl = 21; end
        2, 3: lace = 1;
        4: begin lace = 1; tot = 263; vbl = 21; end
        5: begin lace = 1; f1 = $urandom; end
        6: begin dbl = 1; len = 908; hbl = 124; tot = $urandom_range(420, 625); vbl = 30; dt = $urandom_range(0, 1) ? $urandom_range(0, 100) : 0; dy = dt ? 0 : $urandom_range(0, 30); dx = $urandom_range(0, 60); end
        7: tot = $urandom_range(60, 313);
        8: begin tot = $urandom_range(27, 38); if ($urandom_range(0, 1)) len = 1400; end
        9: if ($urandom_range(0, 2) == 0) en = 0;
        endcase
        rs_at = ($urandom_range(0, 9) == 0 && !last_seg) ? $urandom_range(1, tot) : 0;
    end endtask
    integer cn, cy, cc, cx;
    reg second = 0, pl = 0, pf = 0;
    always @(posedge sys) if (ce) begin
        h <= h + 1;
        if (h == len - 1) begin
            h <= 0;
            if (v == tot - 1) begin
                v <= 0; fid <= fid + 1;
                if (lace && mode != 5) begin f1 <= ~f1; tot = (tot & ~1) | (f1 ? 1 : 0); end      // the two fields differ by a line
                seg_left = seg_left - 1; if (seg_left <= 0 && !last_seg) new_mode;
            end else v <= v + 1;
        end
    end
    // as Agnus: a line begins with its horizontal blanking, the vertical blanking changes where that ends
    reg hbx = 1, vbx = 1;
    always @(posedge sys) if (ce) begin
        hbx <= h < hbl || h >= len; if (h == hbl) vbx <= v < vbl; 
    end
    reg [11:0] vid = 0;
    integer tt = 0;                                  // ticks since the blanking of the line ended, of the tick that is on the wires
    always @(posedge sys) if (ce) begin
        tt = (h == hbl) ? 0 : tt + 1;
        vid <= pv(fid, v - vbl, dbl ? tt - 1 : (tt - 1) / 2);
    end
    // the frame's record, where the writer sees it start
    reg vbq = 1;
    always @(posedge sys) if (ce) begin
        vbq <= vbx;
        if (vbq && !vbx) begin
            frames_seen <= frames_seen + 1;
            second = lace && dut.cap.pair_open && f1 != pf;      // whether the first field was taken is the writer's
            d_dbl[fid & 4095] = dbl; d_lace[fid & 4095] = lace && !(pl && f1 == pf); d_f1[fid & 4095] = f1; d_ok[fid & 4095] = en;
            pl = lace; pf = f1;
            if (!second) begin cx = win_b[8:0]; cy = win_b[16:9]; cc = win_b[23:17]; cn = win_b[33:24]; if (cn > (dbl ? 540 : 270)) cn = dbl ? 540 : 270; if (cc > 90) cc = 90; end
            if (dbl && !win_b[34]) begin d_x[fid & 4095] = dx; d_y[fid & 4095] = dy; d_c[fid & 4095] = 90; d_top[fid & 4095] = dt; d_n[fid & 4095] = 540 - dt; end
            else begin d_x[fid & 4095] = cx; d_y[fid & 4095] = cy; d_c[fid & 4095] = cc; d_top[fid & 4095] = 0; d_n[fid & 4095] = cn; end
            if (tot - vbl - 1 - d_y[fid & 4095] < d_n[fid & 4095]) d_n[fid & 4095] = tot - vbl - 1 - d_y[fid & 4095];
            if (d_n[fid & 4095] < 0 || d_c[fid & 4095] == 0) d_n[fid & 4095] = 0;
            d_px[fid & 4095] = dbl ? len - hbl - 1 : (len - hbl - 1) / 2;
        end
    end
    integer rs_n = 0;
    always @(posedge sys) if (rs_at != 0 && v == rs_at && h == 100) begin rs_n = $urandom_range(3, 3000); rs_at = 0; d_ok[fid & 4095] = 0; pl = 0; end
    else if (rs_n != 0) begin rs_n = rs_n - 1; rst <= 1; pl = 0; end else if ($time > 1000000) rst <= 0;

    // ---- the writer, the port, the registers
    wire fs, fd, fld; wire [1:0] fsb, fdb; wire [2:0] fre; reg [2:0] fr1 = 0, fr2 = 0;
    always @(posedge sys) begin fr1 <= fre; fr2 <= fr1; end
    wire [15:0] frames, losses; wire quiet;
    wire av, ar; wire [26:0] aa; wire [127:0] ad; wire [15:0] am;
    amiga_fb #(.PX32(P32), .FB_BASE_W(FBW), .BUF_LOG2(BL)) dut (.sys_clk(sys), .sys_rst(rst), .ce28(ce), .r({2{vid[11:8]}}), .g({2{vid[7:4]}}), .b({2{vid[3:0]}}), .spr(1'b0),
        .hblank(hbx), .vblank(vbx), .lace(lace), .field1(f1), .weave(1'b1), .mfix(1'b1), .dbl(dbl), .dbl_x(dx), .dbl_y(dy), .dbl_top(dt), .win(win_b), .enable(en), .quiet(quiet),
        .free(fr2), .frame_start_tgl(fs), .start_buf(fsb), .frame_done_tgl(fd), .done_buf(fdb), .field_tgl(fld), .frames(frames), .losses(losses),
        .ui_clk(ui), .ui_rst(1'b0), .a_valid(av), .a_addr(aa), .a_data(ad), .a_mask(am), .a_ready(ar));
    wire e_en, e_rdy, e_wr; wire [26:0] ea; wire [2:0] ec; wire [127:0] ed; wire [15:0] em;
    reg bv = 0; wire br; reg e_rv = 0;
    amiga_eport ep (.ui_clk(ui), .ui_rst(1'b0), .a_valid(av), .a_addr(aa), .a_data(ad), .a_mask(am), .a_ready(ar), .b_valid(bv), .b_we(1'b0), .b_addr(27'h100), .b_data(128'd0), .b_ready(br), .b_rdata(),
        .e_addr(ea), .e_cmd(ec), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(ed), .e_wdf_mask(em), .e_wdf_wren(e_wr), .e_rd_valid(e_rv), .rd_data(128'd0));
    reg we = 0, re = 0; reg [16:0] ca = 0; reg [7:0] cd = 0; wire [7:0] cq; wire cak, px_we; reg vs_ev = 0, fl_ev = 0;
    amiga_regs #(.FB_BUFS(3), .FB_BYTE0(FBB), .FB_SHIFT(BL + 1)) regs (.clk(cpu), .we(we), .re(re), .addr(ca), .wdata(cd), .rdata(cq), .ack(cak), .irq(), .build(32'd0), .ddr_cal(64'd0),
        .px_we(px_we), .px_re(), .px_rdata(8'd0), .sh_we(), .sh_re(), .sh_a(), .sh_rdata(8'd0), .ev_vsync(vs_ev), .ev_flip(fl_ev), .rtc_loaded(1'b1), .rk_room(1'b1), .status(8'd0),
        .frame_start_tgl(fs), .frame_start_buf(fsb), .frame_done_tgl(fd), .frame_done_buf(fdb), .frames(frames), .overruns(losses), .stat_val(32'd0), .mb_req_tgl(1'b0), .mb_req_we(1'b0),
        .mb_req_drv(2'd0), .mb_req_lba(32'd0), .mb_req_tag(4'd0), .dlog_empty(1'b1), .dlog_head(10'd0), .dlog_ovf(1'b0), .diw(40'd0), .fbwin(r_win), .fbwin_tgl(r_wt), .fb_free(fre));

    // ---- the DDR2 port
    integer gap = 0, pause = 0, bw = 0, bmax = 0, bgap = 0;
    assign e_rdy = gap == 0 && pause == 0;
    reg [127:0] mem [0:3 * 540 * WPR - 1];
    integer i, mi, front = 0, back = 0, newest = -1; reg pend = 0;
    initial for (i = 0; i < 3 * 540 * WPR; i = i + 1) mem[i] = {4{32'h5A5A5A5A}};
    wire [26:0] er = ea - FBW;
    always @(posedge ui) begin
        if (pause != 0) pause <= pause - 1;
        else if (gap != 0) gap <= gap - 1;
        e_rv <= e_en && e_rdy && ec == 3'b001;
        if (e_en && e_rdy) begin
            case (profile)
            0: ;
            1: begin gap <= $urandom_range(2, 8); if ($urandom_range(0, 1999) == 0) pause <= 375; end
            2: begin gap <= $urandom_range(5, 11); if ($urandom_range(0, 4999) == 0) pause <= $urandom_range(400, 1900); end
            default: gap <= $urandom_range(10, 20);
            endcase
            if (e_wr) begin
                mi = (er >> BL) * 540 * WPR + (er & ((1 << BL) - 1)) / 8;
                if ((er >> BL) > 2 || (er & ((1 << BL) - 1)) / 8 >= 540 * WPR || er[2:0] != 0) err("a write outside the buffers");
                else begin
                    for (i = 0; i < 16; i = i + 1) if (!em[i]) mem[mi][8*i +: 8] = ed[8*i +: 8];
                    if ((er >> BL) == front || (er >> BL) == back || (er >> BL) == newest) err("a write to a buffer that is shown, committed or the newest");
                end
            end
        end
        if (bv && br) begin bv <= 0; if (bw > bmax) bmax = bw; bgap <= $urandom_range(100, 4000); end
        else if (!bv) begin bw <= 0; if (bgap == 0) bv <= 1; else bgap <= bgap - 1; end
        else bw <= bw + 1;
    end

    // ---- the application and the layer
    task bw8(input [16:0] a, input [7:0] d); begin @(posedge cpu); we <= 1; ca <= a; cd <= d; @(posedge cpu); we <= 0; repeat (4) @(posedge cpu); end endtask
    task br8(input [16:0] a, output [7:0] d); begin @(posedge cpu); re <= 1; ca <= a; @(posedge cpu); re <= 0; @(posedge cpu); while (!cak) @(posedge cpu); d = cq; repeat (2) @(posedge cpu); end endtask
    reg [7:0] sq, sql = 0, la; integer adr, refused = 0;
    initial begin
        #2000000;
        forever begin
            #(1000000 * $urandom_range(100, 2500));
            br8(17'h0AF, sq);
            if (sq != sql) begin
                sql = sq; br8(17'h0AC, la);
                if (la[7]) begin
                    if ($urandom_range(0, 9) == 0) #(1000000 * $urandom_range(1, 45000));      // the poll was held up between the read and the write
                    adr = FBB + (la[1:0] << (BL + 1));
                    for (int j = 0; j < 4; j++) bw8(17'h6088 + j, adr[8*j +: 8]);
                end
            end
            if ($urandom_range(0, 60) == 0 && !last_seg) begin
                bw8(17'h0D0, $urandom_range(0, 90)); bw8(17'h0D1, 0); bw8(17'h0D2, $urandom_range(0, 40)); bw8(17'h0D3, $urandom);
                bw8(17'h0D4, $urandom_range(0, 12) == 0 ? 0 : $urandom_range(20, 95)); adr = $urandom_range(100, 560); bw8(17'h0D6, adr[7:0]); bw8(17'h0D7, adr[15:8]);
            end
        end
    end
    always @(posedge cpu) begin
        if (px_we && ca == 17'h608B) begin back = la[1:0]; pend = 1; end
        if (we && ca == 17'h608B && !px_we) refused = refused + 1;
        vs_ev <= 0; fl_ev <= 0;
    end
    initial begin
        #(1000000 * 3777);
        forever begin
            #(hz == 60 ? 64'd16666000000 : 64'd20031000000);
            if (pend) begin front = back; pend = 0; #60000; @(negedge cpu); fl_ev = 1; end
        end
    end

    // ---- the check of a reported buffer
    integer bad_f, bad_r, bad_p;
    function [11:0] rdp(input integer bi, input integer r, input integer p);
        reg [127:0] w; reg [31:0] q32; reg [15:0] q16;
        begin
            w = mem[(bi * 540 + r) * WPR + (P32 ? p / 4 : p / 8)];
            if (P32) begin q32 = w[32 * (p & 3) +: 32]; rdp = {q32[23:20], q32[15:12], q32[7:4]}; if (q32[31:24] != 0 || q32[19:16] != q32[23:20] || q32[11:8] != q32[15:12] || q32[3:0] != q32[7:4]) rdp = 12'hxxx; end
            else begin q16 = w[16 * (p & 7) +: 16]; rdp = {q16[15:12], q16[10:7], q16[4:1]}; if (q16[11] != q16[15] || q16[6:5] != q16[10:9] || q16[0] != q16[4]) rdp = 12'hxxx; end
        end
    endfunction
    function [11:0] want(input integer f0, input integer f1x, input integer r, input integer p);
        integer f, k, s;
        begin
            f = (d_lace[f0 & 4095] && r[0] != d_f1[f0 & 4095]) ? f1x : f0; want = 0;
            k = d_dbl[f & 4095] ? r - d_top[f & 4095] : r / 2;
            if (k >= 0 && k < d_n[f & 4095] && p < 8 * d_c[f & 4095]) begin
                s = d_x[f & 4095] + p;
                if (s < d_px[f & 4095]) want = pv(f, k + d_y[f & 4095] + 1, s);
                else if (!P32 && !d_dbl[f & 4095] && p / 8 == (d_px[f & 4095] - 1 - d_x[f & 4095]) / 8 && d_px[f & 4095] > d_x[f & 4095] && ((d_px[f & 4095] - d_x[f & 4095]) & 7) != 0) want = pv(f, k + d_y[f & 4095] + 1, d_px[f & 4095] - 1);
            end
        end
    endfunction
    function match(input integer bi, input integer f0, input integer f1x);
        integer r, p;
        begin
            match = 1;
            for (r = 0; r < 540 && match; r = r + 1) for (p = 0; p < 720 && match; p = p + 1)
                if (rdp(bi, r, p) !== want(f0, f1x, r, p)) begin match = 0; bad_f = f0; bad_r = r; bad_p = p; end
        end
    endfunction
    integer dones = 0, last_done_f = 0, gapmax = 0, c, best_f = 0, best_r = -1, best_p = 0, shown_f = -1, single = 0, pairs = 0; reg fdq = 0, ok;
    always @(posedge sys) begin
        if ((!en || rst) ) last_done_f = fid;
        if (fid - last_done_f > gapmax) gapmax = fid - last_done_f;
        fdq <= fd;
        if (fd != fdq) begin
            newest = fdb; dones = dones + 1; last_done_f = fid;
            if (profile != 3) begin
                ok = 0; best_r = -1;
                for (c = fid; c >= 0 && c > fid - 8 && !ok; c = c - 1) if (d_ok[c & 4095]) begin
                    if (d_lace[c & 4095]) begin ok = c > 0 && d_lace[(c-1) & 4095] && match(fdb, c - 1, c); if (ok) pairs = pairs + 1; end
                    else begin ok = match(fdb, c, c); if (ok) single = single + 1; end
                    if (!ok && bad_r > best_r) begin best_r = bad_r; best_p = bad_p; best_f = bad_f; end
                    if (ok) shown_f = c;
                end
                if (!ok) begin err("a reported buffer is not one whole frame"); if (errors < 12) $display("   buffer %0d at frame %0d mode %0d: nearest frame %0d, row %0d pixel %0d: %03x, want %03x (n %0d top %0d cols %0d dbl %0d lace %0d)", fdb, fid, mode, best_f, best_r, best_p, rdp(fdb, best_r, best_p),
                    want(best_f, best_f + 1, best_r, best_p), d_n[best_f & 4095], d_top[best_f & 4095], d_c[best_f & 4095], d_dbl[best_f & 4095], d_lace[best_f & 4095]); end
            end
        end
    end
    integer fd_n0;
    initial begin
        for (i = 0; i < 4096; i = i + 1) d_ok[i] = 0;
        void'($value$plusargs("profile=%d", profile)); void'($value$plusargs("segs=%d", nseg)); void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("hz=%d", hz));
        wait (last_seg && seg_left <= 2);
        en = 0;                                      // the machine's picture stops: the newest complete frame has to be the one on screen
        #(64'd70000000000);
        if (front != newest) err("the newest complete frame is not the one shown");
        if (!quiet) err("the writer does not get quiet");
        if (gapmax > (profile == 3 ? 12 : 8)) err("the picture stood still");
        if (dones < frames_seen / 6) err("too few frames");
        $display("%s tb_fb errors=%0d core=%0d profile=%0d seed=%0d hz=%0d: %0d frames of the machine, %0d reported (%0d whole frames, %0d pairs), %0d dropped, %0d lines lost, longest wait %0d frames, %0d late flips refused, sectors waited %0d clocks at most",
            errors == 0 ? "PASS" : "FAIL", errors, P32 ? 1200 : 500, profile, seed, hz, frames_seen, dones, single, pairs, losses[15:8], losses[7:0], gapmax, refused, bmax);
        $finish;
    end
endmodule
