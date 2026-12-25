// T316 Q2: the A500's frame writer (amiga_fb, fixed window: SKIP_Y 10 lines after vblank, 270 lines) on NTSC frames. agnus_beamcounter.v: vblank is
// vpos <= vbstop (NTSC 20: lines 0..20), a long frame has 263 lines (field1 0), a short one 262 (field1 1, the odd field of an interlaced pair, or a
// program that clears LOF): 242 or 241 lines after vblank, so the window gets 232 or 231 lines. A synthetic Denise stream with those line counts goes into
// the real amiga_fb; the DDR2 side is a row store. Checked: every NTSC frame (long, short, an interlaced pair) completes (one start, one done) and writes
// rows 0..461 with the line they belong to, each once; the rows below (from 464, and 462 / 463 where no line of the frame is) are written once, black, by the
// bottom fill, so no row of an earlier frame is left. The application shows 462 rows in NTSC (amiga.cc NTSC_ROWS, Video::set_view). The control: a PAL frame (287 lines
// after vblank) writes all 540 rows, as the layer shows them in PAL.
`timescale 1ns / 1ps
module tb_fbntsc;
    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg hblank = 1'b1, vblank = 1'b1, lace = 1'b0, field1 = 1'b0;
    reg [3:0] r = 4'd0, g = 4'd0, b = 4'd0;
    reg [1:0] wb_idx = 2'd0;
    wire fstart, fdone, ftgl;
    wire a_valid;
    wire [26:0] a_addr;
    wire [127:0] a_data;
    amiga_fb #(.FB_BASE_W(27'd0), .BUF_STRIDE_W(27'h80000)) dut (
        .sys_clk(clk), .sys_rst(1'b0), .ce28(1'b1), .r(r), .g(g), .b(b), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
        .enable(1'b1), .quiet(), .wb_idx(wb_idx), .frame_start_tgl(fstart), .frame_done_tgl(fdone), .field_tgl(ftgl), .frames(), .overruns(),
        .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(), .ui_clk(clk), .ui_rst(1'b0), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_ready(1'b1));

    // the row store: pixel 0 of every row of the three buffers, and how often the row was written
    reg [15:0] pix0 [0:3*540-1];
    integer    wcnt [0:3*540-1];
    integer i;
    initial for (i = 0; i < 3 * 540; i = i + 1) begin pix0[i] = 16'd0; wcnt[i] = 0; end
    wire [26:0] bufw = a_addr % 27'h80000;
    wire [1:0]  bufn = a_addr / 27'h80000;
    always @(posedge clk) if (a_valid && (bufw % 720) == 0) begin
        pix0[bufn * 540 + bufw / 720] <= a_data[15:0];
        wcnt[bufn * 540 + bufw / 720] <= wcnt[bufn * 540 + bufw / 720] + 1;
    end
    // the colour of window line y of field f, as amiga_fb packs it (RGB565 from 4 bit channels)
    function [15:0] col(input integer y, input f);
        reg [3:0] cr, cg, cb;
        begin cr = y[3:0]; cg = {f, y[6:4]}; cb = {2'b10, y[8:7]}; col = {cr, cr[3], cg, cg[3:2], cb, cb[3]}; end
    endfunction

    integer errors = 0, starts = 0, dones = 0;
    reg fs_q = 1'b0, fd_q = 1'b0;
    always @(posedge clk) begin
        if (fstart !== fs_q) begin starts = starts + 1; fs_q = fstart; end
        if (fdone !== fd_q) begin dones = dones + 1; fd_q = fdone; end
    end
    task check(input ok, input [8*80-1:0] what);
        if (!ok) begin errors = errors + 1; $display("FAIL %0s", what); end
    endtask

    // one field: vb blanked lines, then n lines of 1600 ticks (1560 active); the colour names the window line (the line after vblank - SKIP_Y)
    task field(input l, input f, input integer vb, input integer n);
        integer ln;
        reg [8:0] yy;
        begin
            lace = l; field1 = f;
            vblank = 1'b1; hblank = 1'b1;
            repeat (vb * 1600) @(posedge clk);
            vblank = 1'b0;
            repeat (100) @(posedge clk);
            for (ln = 0; ln < n; ln = ln + 1) begin
                hblank = 1'b0;
                yy = ln - 10; r = yy[3:0]; g = {f, yy[6:4]}; b = {2'b10, yy[8:7]};
                repeat (1560) @(posedge clk);
                hblank = 1'b1;
                repeat (40) @(posedge clk);
            end
            vblank = 1'b1;
        end
    endtask
    task settle; repeat (12000) @(posedge clk); endtask      // the bottom fill of a short frame is 76 rows of 90 words behind the last line

    // buffer bn: rows 0 .. top-1 hold their line (woven: field rr[0], else field f_only) and are written once; rows 464 .. 539 are written once, black (the bottom fill), in a woven pair the odd ones twice (the second field's fill of its own rows)
    task check_buf(input integer bn, input woven, input f_only, input integer top, input [8*48-1:0] what);
        integer rr, bad, extra;
        reg ff;
        begin
            bad = 0; extra = 0;
            for (rr = 0; rr < top; rr = rr + 1) begin
                ff = woven ? rr[0] : f_only;
                if (pix0[bn * 540 + rr] !== col(rr / 2, ff) || wcnt[bn * 540 + rr] != 1) bad = bad + 1;
            end
            for (rr = 464; rr < 540; rr = rr + 1) if (wcnt[bn * 540 + rr] < 1 || wcnt[bn * 540 + rr] > (woven ? 2 : 1) || pix0[bn * 540 + rr] !== 16'd0) extra = extra + 1;
            check(bad == 0, what);
            check(extra == 0, what);
            if (bad != 0 || extra != 0) $display("  buffer %0d: %0d of rows 0..%0d wrong, %0d of rows 464..539 not black once", bn, bad, top - 1, extra);
        end
    endtask
    integer s0, d0, top;
    initial begin
        repeat (100) @(posedge clk);
        // 1. NTSC without interlace: the long frame (263 lines: 21 blanked, 242 after vblank), buffer 0
        wb_idx = 2'd0; s0 = starts; d0 = dones;
        field(1'b0, 1'b0, 21, 242); settle;
        check(starts - s0 == 1 && dones - d0 == 1, "NTSC long frame: one start, one done");
        check_buf(0, 1'b0, 1'b0, 464, "NTSC long frame: rows 0..463 hold lines 0..231, black below");
        // 2. NTSC interlaced: the long even field (242 lines) and the short odd field (241), buffer 1
        wb_idx = 2'd1; s0 = starts; d0 = dones;
        field(1'b1, 1'b0, 21, 242); wb_idx = 2'd2; settle;
        field(1'b1, 1'b1, 21, 241); settle;
        check(starts - s0 == 1 && dones - d0 == 1, "NTSC interlaced pair: one start, one done");
        check_buf(1, 1'b1, 1'b0, 462, "NTSC interlaced pair: rows 0..461 woven, black below");
        check(wcnt[540 + 462] == 1 && pix0[540 + 462] === col(231, 1'b0) && wcnt[540 + 463] == 2 && pix0[540 + 463] === 16'd0, "NTSC interlaced pair: row 462 from the long field, row 463 black");
        // 3. NTSC short frame without interlace (a program that clears LOF: 262 lines), buffer 2
        wb_idx = 2'd2; s0 = starts; d0 = dones;
        field(1'b0, 1'b1, 21, 241); settle;
        check(starts - s0 == 1 && dones - d0 == 1, "NTSC short frame: one start, one done");
        check_buf(2, 1'b0, 1'b1, 462, "NTSC short frame: rows 0..461, black below");
        check(wcnt[2 * 540 + 462] == 1 && wcnt[2 * 540 + 463] == 1 && pix0[2 * 540 + 462] === 16'd0 && pix0[2 * 540 + 463] === 16'd0, "NTSC short frame: rows 462 and 463 black");
        // so: every NTSC frame writes all 540 rows once: rows 0..461 its lines, the rest black
        // 4. the control: a PAL frame (313 lines: 26 blanked, 287 after vblank) fills the window, all 540 rows of buffer 0 again
        wb_idx = 2'd0; s0 = starts; d0 = dones;
        for (i = 0; i < 540; i = i + 1) wcnt[i] = 0;
        field(1'b0, 1'b0, 26, 287); settle;
        check(starts - s0 == 1 && dones - d0 == 1, "PAL frame: one start, one done");
        top = 0; for (i = 0; i < 540; i = i + 1) if (pix0[i] === col(i / 2, 1'b0) && wcnt[i] == 1) top = top + 1;
        check(top == 540, "PAL frame: all 540 rows hold their line");
        if (errors == 0) $display("PASS tb_fbntsc errors=0");
        else $display("FAIL tb_fbntsc errors=%0d", errors);
        $finish;
    end
endmodule
