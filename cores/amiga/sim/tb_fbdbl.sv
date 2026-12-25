// T344 S1-S3, S5: the frame writer in the doubled modes. The real beam counter (agnus_beamcounter.v), programmed over its registers as a monitor driver does, the real amiga_dbl.v and the real
// amiga_fb.v; the pixel colour is the beam position (ticks since the start of the line, line number), so every pixel of the buffer says where it came from.
//   1. PAL: where the window lies (the reference: display window unit 109 is column 0, line 37 is row 0 - the A1200's picture window service has these numbers: 2 * 109 - 182 - 36 = 0, 37 - 27 - 10 = 0)
//   2. DBLPAL with two settings of the blanking, DBLNTSC, a display window at the left edge: one tick a column, one line a row, the middle of the display window in the middle of the
//      buffer, the rows without a line black, every row written once a frame, no line lost (but in the one frame after the mode changed: the black rows of the cut frame reach into it)
//   3. PAL again: as 1.
//   and the machine's rate (amiga_rate) in each.
`timescale 1ns / 1ps
module tb_fbdbl;
    reg clk = 1'b0, ui_clk = 1'b0;
    always #17.5 clk = ~clk;
    always #12 ui_clk = ~ui_clk;
    // ---- the chipset's clocks: a 7 MHz tick every fourth clock, cck its half
    reg [1:0] d4 = 2'd0; reg cck = 1'b0; reg reset = 1'b1; reg ntsc = 1'b0;
    always @(posedge clk) begin d4 <= d4 + 2'd1; if (d4 == 2'd3) cck <= ~cck; end
    wire clk7_en = (d4 == 2'd3);
    reg [15:0] din = 16'd0; reg [8:1] ra = 8'hFF;
    wire [8:0] hpos; wire [10:0] vpos; wire hblank, vblank, hs_n, vs_n, lace, field1; wire [40:0] beam;
    agnus_beamcounter bc (.ce28(1'b1), .clk(clk), .clk7_en(clk7_en), .reset(reset), .cck(cck), .ntsc(ntsc), .aga(1'b1), .ecs(1'b1), .a1k(1'b0), .data_in(din), .data_out(),
        .reg_address_in(ra), .hpos(hpos), .vpos(vpos), ._hsync(hs_n), ._vsync(vs_n), .field1(field1), .lace(lace), ._csync(), .hblank(hblank), .vblank(vblank), .vbl(), .vblend(), .eol(),
        .eof(), .vbl_int(), .htotal_out(), .harddis_out(), .varbeamen_out(), .early_i(1'b0), .beam_o(beam));
    task wr(input [8:0] a, input [15:0] d);
        begin
            @(posedge clk); while (d4 != 2'd0) @(posedge clk);
            ra <= a[8:1]; din <= d; repeat (4) @(posedge clk); ra <= 8'hFF;
        end
    endtask
    // ---- the display window and the mode
    reg [10:0] vs = 11'h2C, ve = 11'h12C; reg [8:0] hs = 9'h81, he = 9'h1C1;
    wire dbl; wire [9:0] dx, dy, dt; wire v60;
    amiga_dbl #(.LOOKS(4'd2)) dm (.clk(clk), .ce28(1'b1), .vblank(vblank), .varbeam(beam[40]), .htotal(beam[39:31]), .vtotal(beam[30:20]), .hbstop(beam[19:11]), .vbstop(beam[10:0]),
        .diw({ve, vs, he, hs}), .dbl(dbl), .dbl_x(dx), .dbl_y(dy), .dbl_top(dt));
    amiga_rate rt (.clk(clk), .hs(~hs_n), .vs(~vs_n), .v60(v60));
    // ---- the picture: the beam position
    // (a PAL line is blanked after its start, so its last pixels come after the counters began the next line: the position counts on until the blanking)
    reg [11:0] h0c = 12'd0, htc = 12'd0; reg [7:0] hp = 8'd0; reg [10:0] vl = 11'd0;
    always @(posedge clk) begin
        hp <= hpos[8:1]; h0c <= (hpos[8:1] == 8'd0 && hp != 8'd0) ? 12'd0 : h0c + 12'd1;
        htc <= hblank ? h0c : htc + 12'd1;
        if (hblank && hpos > 9'd8) vl <= vpos;
    end
    wire [9:0] ht = htc[9:0];
    wire a_valid; wire [26:0] a_addr; wire [127:0] a_data; wire [15:0] a_mask, over;
    reg [7:0] lf = 8'h5A; always @(posedge ui_clk) lf <= {lf[6:0], lf[7] ^ lf[5] ^ lf[4] ^ lf[3]};
    wire a_ready = a_valid & (lf[1:0] != 2'd0);
    wire fd;
`ifdef A1200
    localparam integer PW = 4, WW = 180;
    amiga_fb #(.PX32(1), .FB_BASE_W(27'd0), .BUF_LOG2(20)) dut (.r({2'b00, ht[9:4]}), .g({ht[3:0], vl[9:6]}), .b({vl[5:0], 2'b01}),
`else
    localparam integer PW = 8, WW = 90;
    amiga_fb #(.FB_BASE_W(27'd0), .BUF_LOG2(19)) dut (.r({2{ht[5:2]}}), .g({2{ht[1:0], vl[5:4]}}), .b({2{vl[3:0]}}),
`endif
        .sys_clk(clk), .sys_rst(reset), .ce28(1'b1), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1), .weave(1'b1), .mfix(1'b1), .enable(1'b1), .quiet(),
        .dbl(dbl), .dbl_x(dx), .dbl_y(dy), .dbl_top(dt), .free(3'b001), .win({1'b0, 10'd270, 7'd90, 8'd10, 9'd36}), .frame_start_tgl(), .start_buf(), .frame_done_tgl(fd), .done_buf(), .field_tgl(), .frames(), .losses(over),
        .ui_clk(ui_clk), .ui_rst(reset), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_mask(a_mask), .a_ready(a_ready));
    // ---- the buffer
    reg [31:0] px [0:720*540-1]; reg [9:0] cnt [0:539]; integer i, k, w, row;
    initial for (i = 0; i < 540; i = i + 1) cnt[i] = 0;
    always @(posedge ui_clk) if (a_valid && a_ready) begin
        w = a_addr / 8; row = w / WW; w = w % WW;
        if (row > 539) begin $display("FAIL a write outside the buffer"); $finish; end
        if (w == 0) cnt[row] = cnt[row] + 1;
        for (k = 0; k < PW; k = k + 1)
`ifdef A1200
            px[row * 720 + w * 4 + k] = a_data[32 * k +: 32];
`else
            px[row * 720 + w * 8 + k] = {16'd0, a_data[16 * k +: 16]};
`endif
    end
    // what a pixel says: ticks and line, as far as the core's pixel holds them
`ifdef A1200
    localparam integer MH = 1024, MV = 1024;
    function integer ph(input [31:0] p); ph = {p[21:16], p[15:12]}; endfunction
    function integer pv(input [31:0] p); pv = {p[11:8], p[7:2]}; endfunction
`else
    localparam integer MH = 64, MV = 64;
    function integer ph(input [31:0] p); ph = {p[15:12], p[10:9]}; endfunction
    function integer pv(input [31:0] p); pv = {p[8:7], p[4:1]}; endfunction
`endif
    integer errors = 0, ov0 = 0, r, c, bad, h0, v0, eh, ev, first, last, exp_top, exp_n;
    task check(input ok, input [8*70-1:0] what); if (!ok) begin errors = errors + 1; $display("FAIL %0s", what); end endtask
    task frames(input integer n); repeat (n) begin @(posedge vblank); end endtask
    task pal_ref(input [8*20-1:0] name);
        begin
            check(!dbl, "PAL is no doubled mode"); check(!v60, "PAL is 50 Hz");
            h0 = ph(px[0]); v0 = pv(px[0]);
            check(v0 == 37 % MV, "PAL: row 0 is line 37");
            bad = 0;
            for (r = 0; r < 540; r = r + 1) for (c = 0; c < 700; c = c + 1)
                if (ph(px[r * 720 + c]) != (h0 + 2 * c) % MH || pv(px[r * 720 + c]) != (37 + r / 2) % MV) bad = bad + 1;
            check(bad == 0, "PAL: two ticks a column, a line in two rows");
            $display("%0s: column 0 is tick %0d, %0d wrong", name, h0, bad);
        end
    endtask
    // top: the first row with a line, n: the rows with lines; the columns up to cn are inside the stream
    task dbl_check(input [8*24-1:0] name, input integer top, input integer n, input integer c1, input want60);
        begin
            for (i = 0; i < 540; i = i + 1) cnt[i] = 0;
            frames(1); repeat (20000) @(posedge clk);
            for (i = 0; i < 540; i = i + 1) cnt[i] = 0;
            ov0 = over;
            frames(1); repeat (20000) @(posedge clk);
            check(dbl, "the mode is found"); check(v60 == want60, "the rate");
            bad = 0; for (i = 0; i < 540; i = i + 1) if (cnt[i] > 1) bad = bad + 1;
            check(bad == 0, "every row is written once a frame");
            bad = 0;
            for (r = 0; r < 540; r = r + 1) for (c = 0; c < 720; c = c + 1) begin
                eh = h0 - 1 + 4 * ((hs + he) / 2 - 109) + 2 * ((hs + he) % 2) + c - 360; ev = (vs + ve) / 2 + r - 270;
                if (dx == 0) eh = h0 - 1 - 72 + c + (beam[19:11] - 102) * 4;     // the window starts where the blanking ends (PAL: 36 hires pixels before column 0)
                if (r < top || r >= top + n) begin if (px[r * 720 + c][15:0] != 16'd0) bad = bad + 1; end
                else if (c >= c1 && dx != 0) begin if (px[r * 720 + c][15:0] != 16'd0) bad = bad + 1; end      // the stream has ended: padded with black
                else if (c < c1 && (ph(px[r * 720 + c]) != (eh + 4096) % MH || pv(px[r * 720 + c]) != ev % MV)) begin
                    if (bad < 3) $display("  row %0d column %0d: tick %0d line %0d, expected %0d %0d", r, c, ph(px[r * 720 + c]), pv(px[r * 720 + c]), (eh + 4096) % MH, ev % MV);
                    bad = bad + 1;
                end
            end
            check(bad == 0, "one tick a column, one line a row, in the middle, black around");
            check(over == ov0, "no line lost in a frame");
            $display("%0s: (%0d lost since the start) window %0d/%0d top %0d, %0d wrong", name, over, dx, dy, dt, bad);
        end
    endtask
    task mode(input [15:0] ht8, hbs, hbe, vt, vbe);
        begin
            wr(9'h1C0, ht8); wr(9'h1C4, hbs); wr(9'h1C6, hbe); wr(9'h1C8, vt); wr(9'h1CE, vbe); wr(9'h1DE, 16'h0008); wr(9'h1C2, 16'h0012); wr(9'h1E0, 16'd3); wr(9'h1CA, 16'd6);
            wr(9'h1E2, 16'h0050); wr(9'h1DC, 16'h1B80 | 16'h0020);     // VARVBEN, LOLDIS, VARVSYEN, VARHSYEN, VARBEAMEN, PAL
        end
    endtask
    initial begin
        repeat (40) @(posedge clk); reset = 1'b0;
        frames(4); repeat (4000) @(posedge clk);
        pal_ref("PAL");
        // DBLPAL: 122 colour clocks, 573 lines, 640 x 512
        hs = 9'd75; he = 9'd235; vs = 11'd44; ve = 11'd556;
        mode(16'h0079, 16'h0005, 16'h0019, 16'd572, 16'd30);
        frames(3); dbl_check("DBLPAL, at once", 2, 538, 711, 1'b0);
        // the driver moves the blanking: the picture stays where the display window is
        mode(16'h0079, 16'h0004, 16'h001E, 16'd572, 16'd38);
        frames(6); dbl_check("DBLPAL, other blanking", 10, 530, 703, 1'b0);
        // a display window at the left: the window starts at the end of the blanking
        hs = 9'd60; he = 9'd200;
        frames(6); dbl_check("DBLPAL, left", 10, 530, 700, 1'b0);
        // a display window far to the right: the window stops where 720 ticks still end before the next line
        hs = 9'd200; he = 9'd400;
        frames(6);
        for (i = 0; i < 540; i = i + 1) cnt[i] = 0;
        frames(1); repeat (20000) @(posedge clk); for (i = 0; i < 540; i = i + 1) cnt[i] = 0; frames(1); repeat (20000) @(posedge clk);
        bad = 0; for (i = 0; i < 540; i = i + 1) if (cnt[i] > 1) bad = bad + 1;
        check(bad == 0 && dx == 10'd240, "far right: every row once, the window at its limit");
        $display("far right: window %0d, %0d rows wrong", dx, bad);
        // DBLNTSC: 478 lines, 640 x 400
        hs = 9'd75; he = 9'd235; vs = 11'd36; ve = 11'd436;
        mode(16'h0079, 16'h0005, 16'h0019, 16'd477, 16'd30);
        frames(6); dbl_check("DBLNTSC", 66, 447, 711, 1'b1);
        // back to PAL
        hs = 9'h81; he = 9'h1C1; vs = 11'h2C; ve = 11'h12C; wr(9'h1DC, 16'h0020);
        frames(5); repeat (4000) @(posedge clk);
        pal_ref("PAL again");
        if (errors == 0) $display("PASS tb_fbdbl errors=0"); else $display("FAIL tb_fbdbl errors=%0d", errors);
        $finish;
    end
endmodule
