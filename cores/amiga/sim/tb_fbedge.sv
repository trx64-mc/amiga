// The hand-over of the frame writer's lines to the DDR2 side at the end of a frame (amiga_fb.v, A500; -DA1200 the A1200's copy), with the clocks of the board: sys_clk 113.5 MHz,
// ce28 every fourth clock, ui_clk slower than sys_clk. The last line of the window ends 0 to 40 pixel clocks before or after the vertical blanking begins, so the black fill is
// queued right behind the line. Two hand-overs a clock apart are one pulse shorter than the ui side's sampling: both are lost and the writer waits for ever (0.9.0's first build on
// the board: the picture stopped). Checked: one done per frame, for every distance, over many phases of the two clocks; the next frame still completes.
`timescale 1ns / 1ps
module tb_fbedge;
    reg sys_clk = 1'b0, ui_clk = 1'b0;
    always #4.405 sys_clk = ~sys_clk;
    always #6.0 ui_clk = ~ui_clk;
    reg [1:0] cd = 2'd0; always @(posedge sys_clk) cd <= cd + 2'd1;
    wire ce28 = cd == 2'd3;
    reg hblank = 1'b1, vblank = 1'b1, lace = 1'b0, field1 = 1'b0;
    wire fdone, a_valid, quiet; wire [15:0] overruns;
`ifdef A1200
    amiga_fb #(.FB_BASE_W(27'h2000000), .BUF_STRIDE_W(27'h100000)) dut (.skip_x(9'd36), .skip_y(8'd2), .cols_w(7'd90), .lines(9'd270),
        .r(8'h55), .g(8'h55), .b(8'h55),
`else
    amiga_fb #(.FB_BASE_W(27'd0), .BUF_STRIDE_W(27'h80000)) dut (.r(4'd5), .g(4'd5), .b(4'd5),
`endif
        .sys_clk(sys_clk), .sys_rst(1'b0), .ce28(ce28), .spr(1'b0), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
        .enable(1'b1), .quiet(quiet), .wb_idx(2'd0), .frame_start_tgl(), .frame_done_tgl(fdone), .field_tgl(), .frames(), .overruns(overruns),
        .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(), .ui_clk(ui_clk), .ui_rst(1'b0), .a_valid(a_valid), .a_addr(), .a_data(), .a_ready(a_valid));
    integer fds = 0, stuck = 0, want = 0; reg fd_q = 1'b0;
    always @(posedge sys_clk) if (fdone !== fd_q) begin fds = fds + 1; fd_q = fdone; end
    task px(input integer n); repeat (n) begin @(posedge sys_clk); while (!ce28) @(posedge sys_clk); end endtask
    integer k, p, ln;
    initial begin
        px(50);
        for (p = 0; p < 6; p = p + 1)
            for (k = -40; k <= 40; k = k + 1) begin
                vblank = 1'b0; px(20);
                for (ln = 0; ln < 16; ln = ln + 1) begin
                    hblank = 1'b0; px(1558 + (ln == 15 && k < 0 ? k : 0));
                    if (ln == 15 && k < 0) begin vblank = 1'b1; px(-k); end
                    hblank = 1'b1;
                    if (ln == 15 && k >= 0) begin px(k); vblank = 1'b1; end
                    px(40);
                end
                hblank = 1'b0; px(200); hblank = 1'b1;
                #(p * 1.7 + k * 0.013 + 1.0);
                begin : wt integer t; t = 0; while (!quiet && t < 600000) begin @(posedge sys_clk); t = t + 1; end end
                px(300); want = want + 1;
                if (fds != want) begin stuck = stuck + 1; if (stuck < 4) $display("  the frame did not complete: vblank %0d pixel clocks after the last line (phase %0d)", k, p); want = fds; end
            end
        if (stuck == 0 && overruns == 0) $display("PASS tb_fbedge (%0d frames)", want); else $display("FAIL tb_fbedge: %0d frames did not complete, overruns %0d", stuck, overruns);
        $finish;
    end
endmodule
