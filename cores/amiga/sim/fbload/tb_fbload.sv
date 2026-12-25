// A500 frame writer under the board's real DDR2 load (T259 D40, S23): port of cores/amiga1200/sim/fbload/tb_fbload.sv (D35's bench) to the A500's writer.
// The real parts, as the flat A500 build reads them: cal_seq + ddr2_lean + the DRAM model of models/ddr2_model.v, mig_arb, amiga_mem + amiga_ce on the c_ port,
// amiga_eport + amiga_fb (A500, RGB565, FB_BASE_W / BUF_STRIDE_W as amiga_core.v sets them) on the e_ port, pix_layer (format 1, 720 x 540 -> 1440 x 1080,
// smoothing off) and av_rgb (PORT 1, FMT2 0, RGB) on the v_ port, at 1080p50. Stimulus: a PAL Denise raster at ce28, the HDMI raster, a chip bus load per 7 MHz cycle
// (LOAD 0..3 as the A1200's bench, LOAD 4 the bus full). The bench MEASURES the writer's lost lines (`overruns`), queue depth, time per line, HDMI underruns, A/V late lines and the
// DDR2 command mix, and checks every word the writer hands the arbiter (row and line data: the colour of a pixel encodes the Denise line it came from) and every
// A/V word (T316: from its line's address, in order, also across a pause of the A/V line for an HDMI line).
// Not interlaced (the weave is checked by run_fb.sh).
//   run.sh [LOAD 0..4] [AV 0|1] [LINES] [FAIL_ON_LOSS 0|1]
`timescale 1ps/1ps
module tb_fbload #(
    parameter integer LOAD = 2,
    parameter integer AV = 1,
    parameter integer LINES = 313,                 // Amiga lines to run (313 = one PAL frame)
    parameter integer FAIL_ON_LOSS = 0,
    parameter integer WR_DLY = 700, parameter integer RD_DLY = 900
);
    reg sys_clk = 0, clk200 = 0, pix_clk = 0, cpu_clk = 0;
    always #15859 sys_clk = ~sys_clk;              // 31.5278 MHz (PAL System Mode)
    always #2500  clk200 = ~clk200;
    always #3367  pix_clk = ~pix_clk;              // 148.5 MHz, 1080p50
    always #10000 cpu_clk = ~cpu_clk;
    reg sys_rst = 1'b1;
    initial #100000 sys_rst = 1'b0;

    // ------------------------------------------------------------------ DDR2: controller, calibration, DRAM
    wire [15:0] dq; wire [1:0] dqs_p, dqs_n; wire [12:0] ddr_a; wire [2:0] ddr_ba;
    wire ras_n, cas_n, we_n; wire [0:0] ck_p, ck_n, cke, cs_n, odt; wire [1:0] dm;
    wire ui_clk, ui_rst, calib;
    wire [26:0] app_addr; wire [2:0] app_cmd; wire app_en, app_rdy, app_wdf_wren, app_wdf_rdy;
    wire [127:0] app_wdf_data, app_rd_data; wire [15:0] app_wdf_mask; wire app_rd_data_valid;
    wire        r_we; wire [3:0] r_addr; wire [31:0] r_wdata, r_rdata;
    wire        cs_done, cs_ok, cs_init;
    cal_seq cs (.clk(ui_clk), .rst(ui_rst), .r_we(r_we), .r_addr(r_addr), .r_wdata(r_wdata), .r_rdata(r_rdata),
        .init_done(cs_init), .cal_done(cs_done), .cal_ok(cs_ok), .res_tap0(), .res_tap1(), .res_dly(),
        .res_bs(), .res_w0(), .res_w1(), .res_tr0(), .res_tr1(), .att_hits());
    ddr2_lean lean (
        .ddr2_dq(dq), .ddr2_dqs_n(dqs_n), .ddr2_dqs_p(dqs_p), .ddr2_addr(ddr_a), .ddr2_ba(ddr_ba),
        .ddr2_ras_n(ras_n), .ddr2_cas_n(cas_n), .ddr2_we_n(we_n), .ddr2_ck_p(ck_p), .ddr2_ck_n(ck_n),
        .ddr2_cke(cke), .ddr2_cs_n(cs_n), .ddr2_dm(dm), .ddr2_odt(odt),
        .sys_clk_i(clk200), .sys_rst(sys_rst),
        .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
        .app_wdf_data(app_wdf_data), .app_wdf_end(app_wdf_wren), .app_wdf_mask(app_wdf_mask),
        .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy),
        .app_rd_data(app_rd_data), .app_rd_data_end(), .app_rd_data_valid(app_rd_data_valid),
        .ui_clk(ui_clk), .ui_clk_sync_rst(ui_rst), .init_calib_complete(calib),
        .r_we(r_we), .r_addr(r_addr), .r_wdata(r_wdata), .r_rdata(r_rdata));
    ddr2_board #(.WR_DLY(WR_DLY), .RD_DLY(RD_DLY), .QUIET(1)) board (
        .ddr2_addr(ddr_a), .ddr2_ba(ddr_ba), .ddr2_ras_n(ras_n), .ddr2_cas_n(cas_n), .ddr2_we_n(we_n),
        .ddr2_ck_p(ck_p), .ddr2_ck_n(ck_n), .ddr2_cke(cke), .ddr2_cs_n(cs_n), .ddr2_odt(odt),
        .ddr2_dm(dm), .ddr2_dq(dq), .ddr2_dqs_p(dqs_p), .ddr2_dqs_n(dqs_n),
        .fpga_oe_dq(lean.phy.dq[0].tq === 1'b0), .fpga_oe_dqs(lean.phy.dqs[0].tq === 1'b0));

    // ------------------------------------------------------------------ the arbiter
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en, c_rdy, c_wdf_rdy, c_valid; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask; wire c_wdf_wren;
    wire [26:0] v_addr; wire [2:0] v_cmd; wire v_en, v_rdy, v_wdf_rdy, v_valid, v_urgent; wire [127:0] v_wdf_data; wire [15:0] v_wdf_mask; wire v_wdf_wren;
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en, e_rdy, e_valid; wire [127:0] e_wdf_data; wire [15:0] e_wdf_mask; wire e_wdf_wren;
    wire        dd_rst = ui_rst | ~calib;
    mig_arb arb (.ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
        .req_tgl(3'b000), .addr(78'd0), .we(3'b000), .wdata(96'd0), .be(12'd0), .done_tgl(), .rdata(), .rdata_line(), .rline0(),
        .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask),
        .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy), .c_rd_data(), .c_rd_data_valid(c_valid),
        .v_addr(v_addr), .v_cmd(v_cmd), .v_en(v_en), .v_rdy(v_rdy), .v_wdf_data(v_wdf_data), .v_wdf_mask(v_wdf_mask), .v_wdf_wren(v_wdf_wren),
        .v_wdf_rdy(v_wdf_rdy), .v_rd_data_valid(v_valid), .v_urgent(v_urgent),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_data_valid(e_valid), .ext_wr_tgl(),
        .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data),
        .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data),
        .app_rd_data_valid(app_rd_data_valid));

    // ------------------------------------------------------------------ the Amiga: clock enable, memory (c_), frame writer (e_)
    reg  run_amiga = 1'b0;
    wire ce28_raw; reg [1:0] phase = 2'd2;
    wire pend;
    wire ce28 = ce28_raw & run_amiga;
    reg bus_cs = 0, bus_we = 0; reg [21:0] bus_addr = 0; reg [1:0] bus_be = 2'b11; reg [15:0] bus_din = 0;
    wire clk7_en = (phase == 2'd1);
    amiga_ce ace (.clk(sys_clk), .phase(phase), .pend(pend), .pause(1'b0), .ce28(ce28_raw), .st_hold(), .st_gap_max(), .st_debt());
    amiga_mem mem (.sys_clk(sys_clk), .sys_rst(sys_rst), .flush(~calib), .ce28(ce28), .clk7_en(clk7_en),
        .cs(bus_cs), .we(bus_we), .addr(bus_addr), .be(bus_be), .din(bus_din), .dout(), .dout48(), .pend(pend), .quiet(),
        .p2_sel(1'b0), .p2_wr(1'b0), .p2_addr(25'd0), .p2_be(2'b00), .p2_din(16'd0), .p2_dout(), .p2_dout48(), .p2_ready(),
        .ui_clk(ui_clk), .ui_rst(dd_rst), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy),
        .c_rd_data(app_rd_data), .c_rd_valid(c_valid),
        .st_reads(), .st_miss(), .st_writes(), .st_pf(), .st_pf_used(), .st_cycles(), .st_age_max(), .st_stall_info());

    wire a_valid, a_ready; wire [26:0] a_addr; wire [127:0] a_data; wire [15:0] a_mask;
    amiga_eport eport (.ui_clk(ui_clk), .ui_rst(dd_rst),
        .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_mask(a_mask), .a_ready(a_ready),
        .b_valid(1'b0), .b_we(1'b0), .b_addr(27'd0), .b_data(128'd0), .b_ready(), .b_rdata(),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_valid), .rd_data(app_rd_data));

    // Denise: PAL, 1816 ticks a line (227 colour clocks), hblank the first 310 (753 hires pixels after it), 313 lines, vblank the first 26
    reg [10:0] dh = 11'd0; reg [8:0] dv = 9'd0;
    always @(posedge sys_clk) if (ce28) begin
        if (dh == 11'd1815) begin dh <= 11'd0; dv <= (dv == 9'd312) ? 9'd0 : dv + 9'd1; end
        else dh <= dh + 11'd1;
    end
    wire hblank = dh < 11'd310, vblank = dv < 9'd26;
    reg  f1 = 1'b0;                                // T270: field1 of the field (toggles when the line count wraps, stable at the vblank end)
    always @(posedge sys_clk) if (ce28 && dh == 11'd1815 && dv == 9'd312) f1 <= ~f1;
    wire [3:0] pr = dv[3:0], pg = dv[7:4], pb = {3'b000, dv[8]};      // the Denise line number, dv 0..312, in the 12 bit colour
    // the application's buffer rotation: every buffer but the last complete one is free
    wire [1:0] fd_buf; wire [2:0] free = 3'b111 & ~(3'b001 << fd_buf);
    wire fs_tgl, fd_tgl, fld_tgl; wire [15:0] fb_frames, fb_over;
    reg fs_d = 1'b0; always @(posedge sys_clk) fs_d <= fs_tgl;
    amiga_fb #(.FB_BASE_W(27'h0E80000), .BUF_LOG2(19)) fb (
        .sys_clk(sys_clk), .sys_rst(sys_rst), .ce28(ce28), .r({2{pr}}), .g({2{pg}}), .b({2{pb}}),
        .hblank(hblank), .vblank(vblank), .spr(1'b0), .lace(1'b0), .field1(1'b0), .enable(1'b1), .quiet(), .free(free), .win({1'b0, 10'd270, 7'd90, 8'd10, 9'd36}),
        .frame_start_tgl(fs_tgl), .start_buf(), .frame_done_tgl(fd_tgl), .done_buf(fd_buf), .field_tgl(fld_tgl), .frames(fb_frames), .losses(fb_over),
        /*T270 D12, D13*/ .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(a_mask), .ui_clk(ui_clk), .ui_rst(dd_rst), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_ready(a_ready));

    // the dummy VIC raster of amiga_core (the still capture's input): 504 dots of 4 clocks, 312 lines
    reg [1:0] dph = 2'd0; reg [8:0] dx = 9'd0, dy = 9'd0;
    always @(posedge sys_clk) begin
        dph <= dph + 2'd1;
        if (dph == 2'd3) begin
            if (dx == 9'd503) begin dx <= 9'd0; dy <= (dy == 9'd311) ? 9'd0 : dy + 9'd1; end
            else dx <= dx + 9'd1;
        end
    end

    // ------------------------------------------------------------------ HDMI 1080p50 raster, pixel layer, A/V scan-out
    reg [11:0] hc = 12'd0; reg [10:0] vc = 11'd0;
    always @(posedge pix_clk) begin
        if (hc == 12'd2639) begin hc <= 12'd0; vc <= (vc == 11'd1124) ? 11'd0 : vc + 11'd1; end
        else hc <= hc + 12'd1;
    end
    wire t_de = hc >= 12'd720 && vc >= 11'd45;
    reg        px_we = 1'b0; reg [11:0] px_addr = 12'd0; reg [7:0] px_wdata = 8'd0;
    wire [6:0]   avc_ctrl; wire [15:0] avc_w, avc_h, avc_stride; wire [31:0] avc_front, avc_back; wire avc_cfg, avc_fr, avc_bk;
    wire         a_rq_tgl, a_rq_two, a_rq_pair, a_done_tgl, a_we_a, a_we_b;
    wire [26:4]  a_rq_addr; wire [15:0] a_rq_stride; wire [7:0] a_rq_n; wire [8:0] a_wa; wire [127:0] a_wd;
    pix_layer #(.SMOOTH(1)) pxl (
        .clk_sys(cpu_clk), .we(px_we), .re(1'b0), .addr(px_addr), .wdata(px_wdata), .rdata(), .ev_vsync(), .ev_flip(),
        .ui_clk(ui_clk), .ui_rst(dd_rst), .v_addr(v_addr), .v_cmd(v_cmd), .v_en(v_en),
        .v_rdy(v_rdy), .v_wdf_data(v_wdf_data), .v_wdf_mask(v_wdf_mask), .v_wdf_wren(v_wdf_wren),
        .v_rd_data(app_rd_data), .v_rd_data_valid(v_valid), .v_urgent(v_urgent),
        .av_ctrl(avc_ctrl), .av_w(avc_w), .av_h(avc_h), .av_stride(avc_stride), .av_front(avc_front), .av_back(avc_back),
        .av_cfg_tgl(avc_cfg), .av_front_tgl(avc_fr), .av_back_tgl(avc_bk),
        .a_rq_tgl(a_rq_tgl), .a_rq_addr(a_rq_addr), .a_rq_stride(a_rq_stride), .a_rq_n(a_rq_n), .a_rq_two(a_rq_two), .a_rq_pair(a_rq_pair),
        .a_done_tgl(a_done_tgl), .a_we_a(a_we_a), .a_we_b(a_we_b), .a_wa(a_wa), .a_wd(a_wd),
        .vclk(sys_clk), .pix(4'd0), .px({1'b0, dx}), .py(dy), .v60(1'b0),
        .clk(pix_clk), .ce(1'b1), .hact(12'd1920), .vact(11'd1080), .xact0(12'd720), .yact0(11'd45),
        .rgb_in(24'd0), .de_in(t_de), .hs_in(1'b0), .vs_in(1'b0), .cx_in(hc), .cy_in(vc),
        .rgb(), .de(), .hs(), .vs(), .cx(), .cy());
    av_rgb avr (
        .cpu_clk(cpu_clk), .r_mode(AV != 0 ? 2'd1 : 2'd0), .r_std(2'd1), .r_col(2'd0),
        .r_ctrl(avc_ctrl), .r_w(avc_w), .r_h(avc_h), .r_stride(avc_stride), .r_front(avc_front), .r_back(avc_back),
        .cfg_tgl(avc_cfg), .front_tgl(avc_fr), .back_tgl(avc_bk),
        .pix_y(dy), .vmode(2'd0),
        .a_rq_tgl(a_rq_tgl), .a_rq_addr(a_rq_addr), .a_rq_stride(a_rq_stride), .a_rq_n(a_rq_n), .a_rq_two(a_rq_two), .a_rq_pair(a_rq_pair),
        .a_done_tgl(a_done_tgl), .ui_clk(ui_clk), .a_we_a(a_we_a), .a_we_b(a_we_b), .a_wa(a_wa), .a_wd(a_wd),
        .clk(sys_clk), .r_o(), .g_o(), .b_o(), .syn_n(), .fb());

    task wr32(input [11:0] a, input [31:0] v);
        integer k;
        begin
            for (k = 0; k < 4; k = k + 1) begin
                @(posedge cpu_clk); px_we <= 1'b1; px_addr <= {a[11:2], k[1:0]}; px_wdata <= v[8*k +: 8];
            end
            @(posedge cpu_clk); px_we <= 1'b0;
            repeat (4) @(posedge cpu_clk);
        end
    endtask

    // ------------------------------------------------------------------ chip bus load (one request per 7 MHz bus cycle at most)
    reg [31:0] rng = 32'h2468ace1;
    function [31:0] rnd(input dummy);
        begin rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5); rnd = rng; end
    endfunction
    integer sD = 0, sA = 0, sB [0:3]; initial begin sB[0] = 0; sB[1] = 0; sB[2] = 0; sB[3] = 0; end
    integer pW, pA, pB, pR, pCW, r, k;
    initial begin
        case (LOAD)
        1: begin pW = 0;  pA = 0;  pB = 30; pR = 5;  pCW = 3; end
        2: begin pW = 25; pA = 25; pB = 25; pR = 8;  pCW = 4; end
        3: begin pW = 45; pA = 0;  pB = 30; pR = 10; pCW = 5; end
        4: begin pW = 70; pA = 0;  pB = 25; pR = 3;  pCW = 2; end       // beyond the A1200 bench's loads: the chip bus full, 72 % writes (D40: the margin of the A500 writer)
        default: begin pW = 0; pA = 0; pB = 0; pR = 0; pCW = 0; end
        endcase
    end
    integer n_bw = 0, n_br = 0;
    always @(posedge sys_clk) if (ce28) begin
        phase <= phase + 2'd1;
        if (phase == 2'd1) begin
            r = rnd(0) % 100;
            bus_cs <= 1'b1; bus_we <= 1'b0; bus_be <= 2'b11;
            if (r < pW) begin                                           // blitter D: a stream of writes
                bus_addr <= 22'h010000 + (sD % 32768); sD = sD + 1; bus_we <= 1'b1; bus_din <= rnd(0); n_bw = n_bw + 1;
            end else if (r < pW + pA) begin                             // blitter A: a stream of reads
                bus_addr <= 22'h030000 + (sA % 32768); sA = sA + 1; n_br = n_br + 1;
            end else if (r < pW + pA + pB) begin                        // bitplanes: four streams
                k = rnd(0) % 4; bus_addr <= 22'h050000 + k * 22'h8000 + (sB[k] % 16384); sB[k] = sB[k] + 1; n_br = n_br + 1;
            end else if (r < pW + pA + pB + pR) begin                   // CPU reads
                bus_addr <= 22'h070000 + (rnd(0) % 65536); n_br = n_br + 1;
            end else if (r < pW + pA + pB + pR + pCW) begin             // CPU writes
                bus_addr <= 22'h070000 + (rnd(0) % 65536); bus_we <= 1'b1; bus_din <= rnd(0); n_bw = n_bw + 1;
            end else bus_cs <= 1'b0;
        end
    end

    // ------------------------------------------------------------------ measurements
    // writer: lines handed over, the deepest queue, the time of a line on the ui side (U_IDLE left -> fin), the wait for a_ready per word
    integer infl_max = 0, ln_n = 0, ln_sum = 0, ln_max = 0, ln_t0 = 0, cyc = 0, put_wait = 0, words = 0;
    always @(posedge sys_clk) if (fb.cap.lines > infl_max) infl_max = fb.cap.lines;
    always @(posedge ui_clk) begin
        cyc = cyc + 1;
        if (fb.eng.st == 3'd0 && fb.c_have && !fb.c_out[32]) ln_t0 = cyc;
        if (fb.eng.l_done) begin ln_n = ln_n + 1; ln_sum = ln_sum + (cyc - ln_t0); if (cyc - ln_t0 > ln_max) ln_max = cyc - ln_t0; end
        if (a_valid && !a_ready) put_wait = put_wait + 1;
        if (a_valid && a_ready) words = words + 1;
    end
    // every word the writer hands the arbiter: its red channel is the Denise line it came from (rows 2 k and 2 k + 1 hold window line k, the
    // Denise line skip_y = 10 after the frame's first line fdv), so a word in the wrong row or with another line's data is counted (the last word
    // of a row, window pixels 716-719 = hires 752-755, is the black padding: this raster's line holds 752 pixels after hblank; not checked)
    integer bad_words = 0, wr_words = 0, c_words = 0;
    reg [7:0] wexp;
    reg [26:0] wo; reg [9:0] wrow; reg [7:0] wcol; reg [8:0] wline; reg [15:0] wpx;
    reg [8:0] fdv = 9'd26;
    reg vb_q = 1'b0;                               // T270: a second field starts no buffer (no fs_tgl), so every field start (vblank falling) takes the line too
    always @(posedge sys_clk) begin vb_q <= vblank; if ((fs_tgl != fs_d) || (vb_q && !vblank)) fdv <= dv; end
    always @(posedge ui_clk) if (e_en && e_rdy && e_cmd == 3'b000) begin
        wo = (e_addr - 27'h0E80000) % 27'h80000; wrow = wo / 720; wcol = (wo % 720) / 8; wline = wrow / 2 + 10 + fdv;
        wr_words = wr_words + 1;
        wpx = {wline[3:0], wline[3], wline[7:4], wline[7:6], 3'b000, wline[8], 1'b0};      // {r, r[3], g, g[3:2], b, b[3]} of the colour pr, pg, pb
        // the last word of a row (window pixels 712-719, hires 748-755) holds the repeated last pixel: this raster's line holds 752 pixels after hblank; not checked
        if (wcol < 8'd89 && (e_wdf_data[15:0] !== wpx || e_wdf_data[31:16] !== wpx || e_wdf_data[47:32] !== wpx || e_wdf_data[63:48] !== wpx ||
                              e_wdf_data[79:64] !== wpx || e_wdf_data[95:80] !== wpx || e_wdf_data[111:96] !== wpx || e_wdf_data[127:112] !== wpx)) begin
            bad_words = bad_words + 1;
            if (bad_words < 5) $display("%0t ns: BAD word addr %h (row %0d col %0d) data %h want pixel %h", $time / 1000, e_addr, wrow, wcol, e_wdf_data, wpx);
        end
    end
    // T316 (fetch margin): every A/V line lands whole and in order, also across a pause (pix_layer a_res: an HDMI request took the fetcher and
    // the A/V line went on from its word afterwards): word k of a line comes from the line's first address + 8 k, the words follow each other,
    // and the word the fetcher counts as the line's last is word q_n - 1. The reads in flight are matched to their data in order (MIG returns
    // reads in order). Pauses and whole lines are counted; the lines requested too (a two-line request asks for two). The A1200's bench has the same.
    reg [26:0] vq [0:63];
    integer vq_w = 0, vq_r = 0, av_k = -1, av_bad = 0, av_whole = 0, av_pause = 0, av_req = 0;
    reg [26:0] av_base = 27'd0, av_ra = 27'd0; reg ares_d = 1'b0;
    always @(posedge ui_clk) begin
        ares_d <= pxl.a_res;
        if (pxl.a_res && !ares_d) av_pause = av_pause + 1;
        if (pxl.u_aq[2] != pxl.u_aq[1]) av_req = av_req + (a_rq_two ? 2 : 1);
        if (v_en && v_rdy && v_cmd == 3'b001) begin vq[vq_w % 64] = v_addr; vq_w = vq_w + 1; end
        if (pxl.v_rd_data_valid) begin
            av_ra = vq[vq_r % 64]; vq_r = vq_r + 1;
            if (pxl.a_we_a || pxl.a_we_b) begin
                if (pxl.a_wa[7:0] == 8'd0) av_base = av_ra;
                else if (pxl.a_wa[7:0] != av_k + 1 || av_ra != av_base + {pxl.a_wa[7:0], 3'b000}) begin
                    av_bad = av_bad + 1;
                    if (av_bad < 5) $display("%0t ns: A/V word %0d (line %0s, pair %0d) from %h, the word before %0d, the line from %h", $time / 1000,
                        pxl.a_wa[7:0], pxl.a_we_b ? "B" : "A", pxl.a_wa[8], av_ra, av_k, av_base);
                end
                av_k = pxl.a_wa[7:0];
                if (pxl.run && pxl.rcv_left == 8'd1) begin
                    if (av_k == pxl.q_n - 1) av_whole = av_whole + 1;
                    else begin
                        av_bad = av_bad + 1;
                        if (av_bad < 5) $display("%0t ns: A/V line ends at word %0d of %0d", $time / 1000, av_k, pxl.q_n);
                    end
                end
            end
        end
    end
    // HDMI underruns (pix_layer: a line not in when it starts on screen), A/V lines not in when the window line starts
    integer under = 0, av_late = 0, av_lines = 0; reg ut_d = 1'b0;
    always @(posedge pix_clk) begin ut_d <= pxl.under_tgl; if (pxl.under_tgl != ut_d) under = under + 1; end
    always @(posedge sys_clk) if (avr.hc == avr.HA0 - 12'd1 && avr.row_on) begin
        av_lines = av_lines + 1;
        if (!(avr.lv[0] ? avr.ok1 : avr.ok0)) av_late = av_late + 1;
    end
    // DDR2: accesses launched, turn-arounds, refreshes, commands per client
    integer d_rd = 0, d_wr = 0, d_turn = 0, d_ref = 0, d_idle = 0, k_c = 0, k_e = 0, k_v = 0, k_vw = 0, urg = 0, ncyc = 0;
    always @(posedge ui_clk) if (calib && run_amiga) begin
        ncyc = ncyc + 1;
        if (lean.do_acc && !lean.use_cal) begin
            if (lean.h_rd) d_rd = d_rd + 1; else d_wr = d_wr + 1;
            if (lean.h_rd == lean.last_wr) d_turn = d_turn + 1;
        end
        if (lean.do_ref) d_ref = d_ref + 1;
        if (!lean.q0_v) d_idle = d_idle + 1;
        if (arb.cart) k_c = k_c + 1;
        if (arb.eng) k_e = k_e + 1;
        if (arb.vid) begin k_v = k_v + 1; if (v_cmd == 3'b000) k_vw = k_vw + 1; end
        if (v_urgent) urg = urg + 1;
    end
    // a report every 32 Amiga lines, and every lost line as it happens
    reg [15:0] ov_d = 16'd0; integer amiga_lines = 0; reg [10:0] dh_d = 11'd0;
    always @(posedge sys_clk) begin
        ov_d <= fb_over;
        if (fb_over != ov_d) $display("%0t ns: LOST line (Amiga line %0d, overruns %0d, queue %0d)", $time / 1000, dv, fb_over, fb.cap.lines);
        dh_d <= dh;
        if (run_amiga && dh == 11'd0 && dh_d != 11'd0) begin
            amiga_lines = amiga_lines + 1;
            if (amiga_lines % 32 == 0)
                $display("%0t ns: Amiga line %0d (frame line %0d): lost %0d, queue max %0d, writer line avg %0d max %0d ui clk, words %0d wait/word %0d.%02d | HDMI underruns %0d | A/V late %0d of %0d | DDR2 rd %0d wr %0d turn %0d ref %0d idle %0d.%0d %% | cmds c %0d e %0d v %0d (still %0d) urgent %0d | chip rd %0d wr %0d",
                    $time / 1000, amiga_lines, dv, fb_over, infl_max, ln_n ? ln_sum / ln_n : 0, ln_max, words,
                    words ? put_wait / words : 0, words ? (put_wait * 100 / words) % 100 : 0, under, av_late, av_lines,
                    d_rd, d_wr, d_turn, d_ref, ncyc ? d_idle * 100 / ncyc : 0, ncyc ? (d_idle * 1000 / ncyc) % 10 : 0,
                    k_c, k_e, k_v, k_vw, urg, n_br, n_bw);
        end
    end

    initial begin
        wait (cs_done);
        if (!cs_ok) begin $display("FAIL: calibration"); $finish; end
        // the layer as the A1200 application sets it for 1080p, Scale Fit, Smoothing off: buffer 0, 720 x 540 format 2, 1440 x 1080 at x 240
        wr32(12'h084, 32'h03A00000);
        wr32(12'h090, {16'd540, 16'd720});
        wr32(12'h094, 32'd1440);
        wr32(12'h098, {16'd0, 16'd240});
        wr32(12'h0A8, {16'd1080, 16'd1440});
        wr32(12'h080, 32'h00000003);
        #1000000;
        // start the Amiga at line 28 of its frame, so the window (lines 36 .. 305) comes after a few lines; the HDMI raster 10 lines and the A/V
        // raster 3 lines before the frame start where each takes its settings, so both scan the buffer from the Amiga's first frame on
        @(posedge pix_clk); vc <= 11'd1115; hc <= 12'd0;
        @(posedge sys_clk); avr.ly <= 9'd0; avr.hc <= 12'd0; dv <= 9'd28; dh <= 11'd0;
        @(posedge sys_clk); run_amiga <= 1'b1;
        wait (amiga_lines >= LINES);
        $display("RESULT load %0d av %0d lines %0d: lost %0d, queue max %0d of 3, writer line avg %0d max %0d ui clk (64 us = 4800), wait/word %0d.%02d | HDMI underruns %0d | A/V late %0d of %0d | DDR2 rd %0d wr %0d turn %0d ref %0d (%0d ui clk) | cmds c %0d e %0d v %0d still %0d urgent %0d | words %0d (correction %0d) bad %0d | DRAM errors %0d",
            LOAD, AV, amiga_lines, fb_over, infl_max, ln_n ? ln_sum / ln_n : 0, ln_max, words ? put_wait / words : 0, words ? (put_wait * 100 / words) % 100 : 0,
            under, av_late, av_lines, d_rd, d_wr, d_turn, d_ref, ncyc, k_c, k_e, k_v, k_vw, urg, wr_words, c_words, bad_words, board.dram.errors);
        $display("AVLINES whole %0d of %0d requested, paused by an HDMI line %0d, words out of place %0d", av_whole, av_req, av_pause, av_bad);
        if (bad_words != 0 || av_bad != 0 || (FAIL_ON_LOSS != 0 && (fb_over != 16'd0 || under != 0)))
            $display("FAIL tb_fbload lost %0d underruns %0d A/V words out of place %0d", fb_over, under, av_bad);
        else $display("PASS tb_fbload");
        $finish;
    end
endmodule
