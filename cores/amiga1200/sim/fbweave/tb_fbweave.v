// T259 D30 S15 / discussion 172: the A1200's amiga_fb weaves the two interlace fields into one buffer. A synthetic Denise stream (a line of 56 ticks, 5 blank lines,
// 12 active lines; the window skips 2 lines and 2 pixels and takes 6 lines x 16 pixels) drives the real rtl/amiga_fb.v; wb_idx changes at every frame, so a second field that took it
// would land in another buffer. The pixel is {0, r = source line, g = field1, b = frame id}; the write port is a memory (buffer, row, word) on a 16-bit word address as the
// A1200's buffers (1440 words a row, 0x100000 words a buffer). Expected: a doubled frame fills rows 2y and 2y + 1; a first field fills its rows 2y + f only; the second field
// the other rows of the SAME buffer; one frame_start and one frame_done per pair, one field_tgl toggle per field.
`timescale 1ns / 1ps
module tb;
    reg sys_clk = 0, ui_clk = 0;
    always #5 sys_clk = ~sys_clk;
    always #3.5 ui_clk = ~ui_clk;
    reg hblank = 1, vblank = 1, lace = 0, field1 = 0;
    reg [7:0] r = 0, g = 0, b = 0;
    reg [1:0] wb_idx = 0;
    wire fs, fd, fld, a_valid, quiet;
    wire [15:0] frames, overruns;
    wire [26:0] a_addr; wire [127:0] a_data;
    amiga_fb #(.FB_BASE_W(27'h2000000), .BUF_STRIDE_W(27'h100000)) dut (
        .skip_x(9'd2), .skip_y(8'd2), .cols_w(7'd2), .lines(9'd6),
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(1'b1), .r(r), .g(g), .b(b), .spr(1'b1), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
        .enable(1'b1), .quiet(quiet), .wb_idx(wb_idx), .frame_start_tgl(fs), .frame_done_tgl(fd), .field_tgl(fld), .frames(frames), .overruns(overruns),
        /*T270 D12, D13*/ .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(), .ui_clk(ui_clk), .ui_rst(1'b0), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_ready(1'b1));
    reg [127:0] mem [0:3*16*16-1];
    integer i, errors = 0, nfs = 0, nfd = 0, nfld = 0, bad_addr = 0;
    initial for (i = 0; i < 3*16*16; i = i + 1) mem[i] = 128'd0;
    reg fs_q = 0, fd_q = 0, fld_q = 0;
    always @(posedge sys_clk) begin
        fs_q <= fs; fd_q <= fd; fld_q <= fld;
        if (fs != fs_q) nfs = nfs + 1;
        if (fd != fd_q) nfd = nfd + 1;
        if (fld != fld_q) nfld = nfld + 1;
    end
    reg [26:0] off; integer bf, rem, row, wd;
    always @(posedge ui_clk) if (a_valid) begin
        off = a_addr - 27'h2000000;
        bf = off / 27'h100000; rem = off % 27'h100000; row = rem / 1440; wd = (rem % 1440) / 8;
        if (bf > 2 || row > 15 || wd > 15 || (rem % 1440) % 8 != 0) bad_addr = bad_addr + 1;
        else mem[bf*256 + row*16 + wd] = a_data;
    end
    task chk(input integer bf, input integer row, input [7:0] er, input [7:0] eg, input [7:0] eb);
        integer w;
        begin
            for (w = 0; w < 4; w = w + 1)
                if (mem[bf*256 + row*16 + w] !== {4{8'h00, er, eg, eb}}) begin
                    errors = errors + 1;
                    $display("FAIL buf %0d row %0d word %0d = %h, want r %0d g %0d b %0d", bf, row, w, mem[bf*256 + row*16 + w], er, eg, eb);
                end
        end
    endtask
    task chk0(input integer bf, input integer row);
        integer w;
        begin
            for (w = 0; w < 16; w = w + 1)
                if (mem[bf*256 + row*16 + w] !== 128'd0) begin errors = errors + 1; $display("FAIL buf %0d row %0d word %0d written: %h", bf, row, w, mem[bf*256 + row*16 + w]); end
        end
    endtask
    // a doubled frame (all six lines to rows 2y, 2y + 1) or a field f (rows 2y + f only): the buffer bf holds (r = 2 + y, g, b = fid) there
    task chkf(input integer bf, input integer dbl, input integer f, input [7:0] fid);
        integer y;
        begin
            for (y = 0; y < 6; y = y + 1) begin
                if (dbl) begin chk(bf, 2*y, 2 + y, 0, fid); chk(bf, 2*y + 1, 2 + y, 0, fid); end
                else chk(bf, 2*y + f, 2 + y, f, fid);
            end
        end
    endtask
    // T270 D8: a second field B (parity pb, frame id fb) corrects the rows of the first field A above its lines inside the moving blocks. Here spr is held high (every pixel is a sprite pixel, T270 D11), so every
    // block moves: the A row of B line k (k >= 1; k = 0 only when pb = 1) is the mean of B lines k - 1 and k (the mean of 2 + k - 1 and 2 + k is k + 1), B line 0 alone; the A row
    // below B's last line (pb = 0, row 11) is left as A wrote it (frame fa, g = 1)
    task chkc(input integer bf, input integer pb, input [7:0] fa, input [7:0] fb);
        integer k;
        begin
            for (k = 0; k < 6; k = k + 1) begin
                chk(bf, 2*k + pb, 2 + k, pb, fb);
                if (k > 0) chk(bf, 2*k + pb - 1, k + 1, pb, fb);
                else if (pb == 1) chk(bf, 0, 2, pb, fb);
            end
            if (pb == 0) chk(bf, 11, 7, 1, fa);
        end
    endtask
    task frame(input [7:0] fid, input lc, input f1, input [1:0] wi);
        integer k, t, ly;
        begin
            lace = lc; field1 = f1; wb_idx = wi; b = fid;
            for (k = 0; k < 20; k = k + 1) begin
                ly = k - 5;
                for (t = 0; t < 56; t = t + 1) begin
                    hblank = (t < 8);
                    if (t == 4) vblank = (k < 5 || k >= 17);
                    r = (ly < 0) ? 8'd0 : ly[7:0]; g = {7'd0, f1 & lc};
                    @(posedge sys_clk);
                end
            end
            repeat (400) @(posedge sys_clk);
        end
    endtask
    task counts(input integer es, input integer ed, input integer ef);
        begin
            if (nfs != es || nfd != ed || nfld != ef) begin errors = errors + 1; $display("FAIL toggles start %0d done %0d field %0d, want %0d %0d %0d", nfs, nfd, nfld, es, ed, ef); end
        end
    endtask
    initial begin
        repeat (20) @(posedge sys_clk);
        frame(1, 0, 0, 1);  counts(1, 1, 1); chkf(1, 1, 0, 1);                                   // doubled, buffer 1
        frame(2, 1, 0, 2);  counts(2, 1, 2); chkf(2, 0, 0, 2); for (i = 0; i < 6; i = i + 1) chk0(2, 2*i + 1);      // first field 0: even rows only
        frame(3, 1, 1, 0);  counts(2, 2, 3); chkc(2, 1, 2, 3); chk0(0, 0);      // second field: the SAME buffer 2 (wb_idx said 0)
        frame(4, 1, 1, 1);  counts(3, 2, 4);                                                       // first field 1 into buffer 1: odd rows overwritten, even rows still frame 1
        for (i = 0; i < 6; i = i + 1) begin chk(1, 2*i + 1, 2 + i, 1, 4); chk(1, 2*i, 2 + i, 0, 1); end
        frame(5, 1, 0, 2);  counts(3, 3, 5); chkc(1, 0, 4, 5); chkc(2, 1, 2, 3);   // second field 0 into buffer 1 (wb_idx said 2); buffer 2 untouched
        frame(6, 1, 1, 0);  counts(4, 3, 6); chkf(0, 0, 1, 6); chk0(0, 0);                         // a new pair starts with whichever field comes first (1)
        frame(7, 1, 1, 2);  counts(5, 3, 7);                                                       // field 1 again: the pair was not completed, a new first field, buffer 2
        for (i = 0; i < 6; i = i + 1) begin chk(2, 2*i + 1, 2 + i, 1, 7); if (i == 0) chk(2, 0, 2, 1, 3); else chk(2, 2*i, i + 1, 1, 3); end
        frame(8, 0, 0, 1);  counts(6, 4, 8); chkf(1, 1, 0, 8);                                     // lace off: a doubled frame again
        frame(9, 1, 0, 0);  counts(7, 4, 9);                                                       // an open pair ...
        frame(10, 0, 0, 2); counts(8, 5, 10); chkf(2, 1, 0, 10);                                   // ... lace turns off: the next frame is a doubled one in its own buffer
        for (i = 12; i < 16; i = i + 1) chk0(0, i);                                                // nothing outside the window
        if (bad_addr != 0) begin errors = errors + 1; $display("FAIL %0d writes outside the buffers", bad_addr); end
        if (overruns != 0) begin errors = errors + 1; $display("FAIL overruns %0d", overruns); end
        if (frames != 5) begin errors = errors + 1; $display("FAIL frames %0d, want 5 (one a doubled frame or a woven pair)", frames); end
        if (errors == 0) $display("PASS tb_fbweave: 10 frames (5 doubled / woven complete, 3 first fields without done), field toggles 10, errors=0");
        else $display("FAIL tb_fbweave errors=%0d", errors);
        $finish;
    end
endmodule
