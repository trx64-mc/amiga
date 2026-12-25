// T259 D30 S15 / discussion 172: amiga_fb weaves the two fields of an interlaced screen into one buffer. A synthetic Denise stream
// (hblank, vblank, lace, field1, a colour that names the field and the line) goes into the real amiga_fb; the DDR2 side is a row
// store. Checked: without lace every line is in rows 2 y and 2 y + 1 and one start and one done toggle come per frame; with lace
// the line y of field f is in row 2 y + f only, both fields are in the buffer the first field took (wb_idx moves in between), one
// start toggle per pair, the done toggle only after the second field, and a pair that begins with the odd field is the same; a
// field toggle: one per field; a field with lace turned off in between completes the pair as a doubled one.
`timescale 1ns / 1ps
module tb_fbweave;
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
        /*T270 D12, D13*/ .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(), .ui_clk(clk), .ui_rst(1'b0), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_ready(1'b1));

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
    // the colour of line y (0 .. 269) of field f, as amiga_fb packs it (RGB565 from 4 bit channels)
    function [15:0] col(input integer y, input f);
        reg [3:0] cr, cg, cb;
        begin cr = y[3:0]; cg = {f, y[6:4]}; cb = {2'b10, y[8:7]}; col = {cr, cr[3], cg, cg[3:2], cb, cb[3]}; end
    endfunction

    integer errors = 0, nline, starts = 0, dones = 0, fields = 0;
    reg fs_q = 1'b0, fd_q = 1'b0, ft_q = 1'b0;
    always @(posedge clk) begin
        if (fstart !== fs_q) begin starts = starts + 1; fs_q = fstart; end
        if (fdone !== fd_q) begin dones = dones + 1; fd_q = fdone; end
        if (ftgl !== ft_q) begin fields = fields + 1; ft_q = ftgl; end
    end
    task check(input ok, input [8*80-1:0] what);
        if (!ok) begin errors = errors + 1; $display("FAIL %0s", what); end
    endtask

    // one field: 20 blanked lines, then 285 lines of 1600 ticks (1560 active); the colour names the line
    task field(input l, input f);
        integer ln;
        reg [8:0] yy;
        begin
            lace = l; field1 = f;
            vblank = 1'b1; hblank = 1'b1;
            repeat (20 * 1600) @(posedge clk);
            vblank = 1'b0;
            repeat (100) @(posedge clk);
            for (ln = 0; ln < 285; ln = ln + 1) begin
                hblank = 1'b0; nline = ln;
                yy = ln - 10; r = yy[3:0]; g = {f, yy[6:4]}; b = {2'b10, yy[8:7]};
                repeat (1560) @(posedge clk);
                hblank = 1'b1;
                repeat (40) @(posedge clk);
            end
            vblank = 1'b1;
        end
    endtask
    task settle; repeat (4000) @(posedge clk); endtask

    // a whole buffer: row rr must hold the line y = rr / 2 of field ff(rr)
    task check_buf(input integer bn, input woven, input integer f_only, input [8*40-1:0] what);
        integer rr, bad;
        reg ff;
        begin
            bad = 0;
            for (rr = 0; rr < 540; rr = rr + 1) begin
                ff = woven ? rr[0] : f_only[0];
                if (pix0[bn * 540 + rr] !== col(rr / 2, ff)) bad = bad + 1;
            end
            check(bad == 0, what);
            if (bad != 0) $display("  buffer %0d: %0d of 540 rows wrong", bn, bad);
        end
    endtask
    integer s0, d0, w0, f0;
    initial begin
        repeat (100) @(posedge clk);
        // 0. T270: one pair into buffer 0 first (D11: spr is tied low, no block holds a sprite pixel, so no row of any pair below is corrected and every row is written once)
        wb_idx = 2'd0;
        field(1'b1, 1'b0); field(1'b1, 1'b1); settle;
        // 1. no interlace: doubled lines, one start and one done a frame, buffer 0
        wb_idx = 2'd0; s0 = starts; d0 = dones;
        field(1'b0, 1'b0); settle;
        check(starts - s0 == 1 && dones - d0 == 1, "non-lace: one start, one done");
        check_buf(0, 1'b0, 0, "non-lace: every line in rows 2y and 2y+1");
        // 2. interlace, the even field first, into buffer 1; wb_idx moves to 2 after the first field began
        wb_idx = 2'd1; s0 = starts; d0 = dones; f0 = fields;
        field(1'b1, 1'b0); wb_idx = 2'd2; settle;
        check(starts - s0 == 1, "lace pair 1: start toggled by the first field");
        check(dones - d0 == 0, "lace pair 1: no done after the first field");
        field(1'b1, 1'b1); settle;
        check(fields - f0 == 2, "lace pair 1: the field toggle (HDMI follow) comes every field, twice a pair");
        check(starts - s0 == 1, "lace pair 1: the second field did not start a buffer");
        check(dones - d0 == 1, "lace pair 1: one done after the second field");
        check_buf(1, 1'b1, 0, "lace pair 1: even field on even rows, odd on odd");
        w0 = 0; for (i = 0; i < 540; i = i + 1) w0 = w0 + wcnt[2 * 540 + i];
        check(w0 == 0, "lace pair 1: nothing written to the buffer wb_idx moved to");
        for (i = 0; i < 540; i = i + 1) check(wcnt[540 + i] == ((i == 539) ? 2 : 1), "lace pair 1: every row of the pair written once (row 539 twice: black by the first field's bottom fill, then its line)");
        // 3. interlace, the odd field first, buffer 2
        s0 = starts; d0 = dones;
        field(1'b1, 1'b1); wb_idx = 2'd0; settle;
        check(dones - d0 == 0, "lace pair 2: no done after the odd first field");
        field(1'b1, 1'b0); settle;
        check(starts - s0 == 1 && dones - d0 == 1, "lace pair 2: one start, one done");
        check_buf(2, 1'b1, 0, "lace pair 2: odd field first, same rows");
        // 4. interlace on for one field, off for the next: the second is a doubled frame in the same buffer, one pair
        wb_idx = 2'd1; s0 = starts; d0 = dones;
        field(1'b1, 1'b0); wb_idx = 2'd0; settle;
        field(1'b0, 1'b0); settle;
        check(starts - s0 == 1 && dones - d0 == 1, "lace off in a pair: one start, one done");
        check_buf(1, 1'b0, 0, "lace off in a pair: the doubled field covers all rows");
        // 5. back to no interlace: the doubled path as in 1.
        wb_idx = 2'd2; s0 = starts; d0 = dones;
        field(1'b0, 1'b0); settle;
        field(1'b0, 1'b0); settle;
        check(starts - s0 == 2 && dones - d0 == 2, "non-lace again: one start and one done a frame");
        check_buf(2, 1'b0, 0, "non-lace again: doubled lines");
        if (errors == 0) $display("PASS tb_fbweave errors=0");
        else $display("FAIL tb_fbweave errors=%0d", errors);
        $finish;
    end
endmodule
