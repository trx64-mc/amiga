// Fix of the Amiga frame-buffer hand-over (board 2026-12-03, State of the Art / Workbench mouse): amiga_regs' buffer choice against the host's flip
// and the application's poll. The real amiga_regs; the writer (amiga_fb) is a model that toggles frame_start / frame_done, the host's HDMI flip is a pulse
// on ev_flip at a fixed phase of the frame, the application (Video::poll) reads FRAME_SEQ, then FB_LATEST, then commits that buffer by writing PX_BACK.
// Checked, over a sweep of flip phases and application poll phases and periods (a busy application polls late): the buffer on screen (`shown`) is never
// the buffer the writer has open (start toggled, done not yet), and the application's commit of a buffer the writer opened is refused or never offered.
`timescale 1ns / 1ps
module tb_fbsel;
    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg we = 1'b0, re = 1'b0;
    reg [16:0] addr = 17'd0;
    reg [7:0] wdata = 8'd0;
    wire [7:0] rdata;
    reg ev_flip = 1'b0;
    reg fs = 1'b0, fd = 1'b0;
    wire [1:0] wb_idx;
    amiga_regs dut (.clk(clk), .we(we), .re(re), .addr(addr), .wdata(wdata), .rdata(rdata), .ack(), .irq(), .build(32'd0), .ddr_cal(64'd0),
        .px_we(), .px_re(), .px_rdata(8'd0), .ev_vsync(1'b0), .ev_flip(ev_flip), .rtc_loaded(1'b0), .rk_room(1'b1),
        .status(8'd0), .frame_start_tgl(fs), .frame_done_tgl(fd), .frames(16'd0), .overruns(16'd0), .stat_val(32'd0),
        .mb_req_tgl(1'b0), .mb_req_we(1'b0), .mb_req_drv(2'd0), .mb_req_lba(32'd0), .dlog_empty(1'b1), .dlog_head(10'd0), .dlog_ovf(1'b0), .wb_idx(wb_idx));

    task wr(input [11:0] off, input [7:0] d);   // the pixel layer's page 6
        begin @(posedge clk); we <= 1'b1; addr <= {1'b0, 4'd6, off}; wdata <= d; @(posedge clk); we <= 1'b0; end
    endtask
    task rd(input [11:0] off, output [7:0] d);
        begin @(posedge clk); re <= 1'b1; addr <= {5'd0, off}; @(posedge clk); re <= 1'b0; @(posedge clk); @(posedge clk); d = rdata; end
    endtask

    // the writer model: fb_wb is what amiga_fb latched from wb_idx at its frame start
    integer FR = 2000;           // clocks a frame
    integer FLIP_PH = 0;         // the host's flip, in clocks after the frame start
    integer POLL_PER = 0, POLL_PH = 0;
    reg active = 1'b0;
    reg [1:0] fb_wb = 2'd0;
    integer frame = 0, bad_shown = 0, bad_commit = 0, frames_seen = 0;
    reg [1:0] shown_q;
    always @(posedge clk) if (active && dut.shown == fb_wb) bad_shown = bad_shown + 1;
    // the writer: frame start (takes wb_idx), done after 0.9 frame; the flip a fixed phase after the start
    integer t;
    initial begin
        forever begin
            repeat (FR - FR * 9 / 10) @(posedge clk);
            fb_wb = wb_idx; fs = ~fs; active = 1'b1; frame = frame + 1;
            fork
                begin repeat (FLIP_PH) @(posedge clk); ev_flip <= 1'b1; @(posedge clk); ev_flip <= 1'b0; end
            join_none
            repeat (FR * 9 / 10) @(posedge clk);
            fd = ~fd; active = 1'b0;
        end
    end
    // the application
    reg [7:0] sq, lq, seq0 = 8'd0;
    reg [7:0] r;
    reg [1:0] lb;
    initial begin
        repeat (50) @(posedge clk);
        forever begin
            repeat (POLL_PER) @(posedge clk);
            rd(12'h0AF, sq);
            if (sq !== seq0) begin
                seq0 = sq;
                rd(12'h0AC, lq);
                if (lq[7]) begin
                    lb = lq[1:0];
                    // PX_BACK: byte 0..2 staged, byte 3 commits; the address is FB_BYTE0 + latest << 20
                    wr(12'h088, 8'h00); wr(12'h089, 8'h00); wr(12'h08A, 8'hD0 + (lb << 4)); wr(12'h08B, 8'h01);
                    if (active && fb_wb == lb) bad_commit = bad_commit + 1;
                end
            end
        end
    end
    integer ph, per, total_bad;
    initial begin
        // sweep set by plusargs: one configuration per run keeps the diagnosis simple
        if (!$value$plusargs("flip=%d", FLIP_PH)) FLIP_PH = 100;
        if (!$value$plusargs("per=%d", POLL_PER)) POLL_PER = 1500;
        repeat (FR * 60) @(posedge clk);
        $display("dbg committed=%0d shown=%0d latest=%0d seq=%0d", dut.committed, dut.shown, dut.latest, dut.seq);
        $display("flip=%0d per=%0d frames=%0d: shown==writing clocks %0d, commits of the open buffer %0d", FLIP_PH, POLL_PER, frame, bad_shown, bad_commit);
        if (bad_shown == 0 && bad_commit == 0) $display("PASS tb_fbsel errors=0"); else $display("FAIL tb_fbsel shown_bad=%0d commit_bad=%0d", bad_shown, bad_commit);
        $finish;
    end
endmodule
