// A1200 frame writer under the board's real DDR2 load (analysis of the black / half-black HDMI lines, board 2026-12-05, Spaceballs).
// The real parts, as the flat A1200 build reads them: cal_seq + ddr2_lean + the DRAM model of models/ddr2_model.v (cycle exact controller:
// 2-entry queue, closed page, 6-cycle read/write turn-around, refresh), mig_arb, amiga_mem (A1200) + amiga_ce on the c_ port, amiga_eport +
// amiga_fb (A1200) on the e_ port, pix_layer (HDMI line fetches, still capture) and av_rgb (the A/V scan-out, D30) on the v_ port.
// Stimulus: a PAL Denise raster at ce28 (1816 ticks a line, 310 of them hblank, 313 lines, 26 of them vblank), a 1080p50 HDMI raster
// (148.5 MHz, 2640 x 1125) with the layer at Fit (720 x 540 format 2 -> 1440 x 1080, smoothing off), the Amiga's dummy raster for the still,
// and a chip bus load per 7 MHz bus cycle (LOAD, below). The bench MEASURES the writer's lost lines (amiga_fb `overruns`), its queue depth,
// its time per line, the HDMI underruns (pix_layer under_tgl), the A/V lines not in in time and the DDR2 command mix; it checks every word
// the writer hands the arbiter (row and line data) and every A/V word (T316: from its line's address, in order, also across a pause);
// FAIL_ON_LOSS = 1 makes a lost line or an underrun red as well.
// Measured 2026-12-05 on integration a7c61fc07 (one Amiga frame, 285 lines): LOAD 3 with A/V on loses 7 lines (queue 3 of 3, the writer
// needs 5,448 ui_clk a line on average, 7,849 at most, against 4,800 for 64 us); A/V off or LOAD 2 lose none (queue max 1 / 2).
//   LOAD 0: no chip traffic. 1: Workbench-like (30 % stream reads, 5 % random reads, 3 % writes). 2: blitter fill (25 % D writes in a stream,
//   25 % A reads, 25 % bitplane reads, 8 % CPU reads, 4 % CPU writes). 3: heavy writes (45 % D writes, 30 % bitplane reads, 10 % CPU reads,
//   5 % CPU writes).  AV: the A/V port's mode (1 RGB = the register's power-on value, 0 off).
`timescale 1ps/1ps
module tb_fbload #(
    parameter integer LOAD = 2,
    parameter integer AV = 1,
    parameter integer LINES = 313,                 // Amiga lines to run (313 = one PAL frame)
    parameter integer FAIL_ON_LOSS = 0,
    parameter integer MODE = 2,                    // T316: the HDMI row of hdmi_modes_amiga.vh: 2 = 1080p50, 5 = 1280 x 1024 at 50 Hz, 11 = 1280 x 1024 at 60 Hz
    parameter integer SCALE = 1,                   // T316: the layer as the application lays it out for MODE (video_layout_aspect): 1 = Fit, 0 = Integer
    parameter integer DBG = 0,                     // T316: 1 = a line per HDMI underrun (what the late line waited for)
    parameter integer LACE = 0,                    // T270 S14: 1 = an interlaced stream (field1 toggles every frame), spr held high: every block holds a sprite pixel (every block moving: the worst case of D8, D11)
    parameter integer WR_DLY = 700, parameter integer RD_DLY = 900
);
    reg sys_clk = 0, clk200 = 0, pix_clk = 0, cpu_clk = 0;
    always #15859 sys_clk = ~sys_clk;              // 31.5278 MHz (PAL System Mode)
    always #2500  clk200 = ~clk200;
    // the row's raster as hdmi_timing runs it (hm_row: total = active + porches + sync; xact0 / yact0 = front porch + sync + back porch) and its pixel clock (hm_rate)
    localparam integer PIXH = MODE == 5 ? 5425 : MODE == 11 ? 4693 : 3367;        // half periods: 92.161862, 106.548910, 148.5 MHz
    localparam [11:0] HT1 = MODE == 2 ? 12'd2639 : 12'd1687;
    localparam [10:0] VT1 = MODE == 5 ? 11'd1091 : MODE == 11 ? 11'd1051 : 11'd1124;
    localparam [11:0] HACT = MODE == 2 ? 12'd1920 : 12'd1280, XA0 = MODE == 2 ? 12'd720 : 12'd408;
    localparam [10:0] VACT = MODE == 2 ? 11'd1080 : 11'd1024, YA0 = MODE == 5 ? 11'd68 : MODE == 11 ? 11'd28 : 11'd45;
    // the layer (720 x 540 source): 1080p Fit / Integer 1440 x 1080 at 240, 0; 1280 x 1024 Fit 1280 x 960 at 0, 32, Integer 720 x 540 at 280, 242 (test_scale.cc's layouts)
    localparam [15:0] OW = MODE == 2 ? 16'd1440 : SCALE != 0 ? 16'd1280 : 16'd720, OH = MODE == 2 ? 16'd1080 : SCALE != 0 ? 16'd960 : 16'd540;
    localparam [15:0] LX0 = MODE == 2 ? 16'd240 : SCALE != 0 ? 16'd0 : 16'd280, LY0 = MODE == 2 ? 16'd0 : SCALE != 0 ? 16'd32 : 16'd242;
    always #(PIXH) pix_clk = ~pix_clk;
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
    reg  [7:0] fcnt = 8'd0;                        // field counter: the blue channel of a lace stream (the motion is spr, held high, D11)
    always @(posedge sys_clk) if (ce28 && dh == 11'd1815 && dv == 9'd312) begin f1 <= ~f1; fcnt <= fcnt + 8'd1; end
    wire [7:0] pr = dv[7:0], pg = dh[10:3], pb = (LACE != 0) ? fcnt : 8'h55;
    reg  [1:0] wb_idx = 2'd0;
    wire fs_tgl, fd_tgl, fld_tgl; wire [15:0] fb_frames, fb_over;
    amiga_fb #(.FB_BASE_W(27'h2000000), .BUF_STRIDE_W(27'h100000)) fb (
        .sys_clk(sys_clk), .sys_rst(sys_rst), .ce28(ce28), .r(pr), .g(pg), .b(pb), .spr(LACE != 0),   // D11: every pixel of an interlaced stream is a sprite pixel, every block moves (the worst case)
        .hblank(hblank), .vblank(vblank), .lace(LACE != 0), .field1(f1 & (LACE != 0)), .enable(1'b1), .quiet(), .wb_idx(wb_idx),
        .skip_x(9'd36), .skip_y(8'd10), .cols_w(7'd90), .lines(9'd270),
        .frame_start_tgl(fs_tgl), .frame_done_tgl(fd_tgl), .field_tgl(fld_tgl), .frames(fb_frames), .overruns(fb_over),
        /*T270 D12, D13*/ .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(1'b1), .mfix(1'b1), .a_mask(a_mask), .ui_clk(ui_clk), .ui_rst(dd_rst), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_ready(a_ready));
    // the application's buffer rotation (amiga_regs pick: the next of three)
    reg fs_d = 1'b0;
    always @(posedge sys_clk) begin fs_d <= fs_tgl; if (fs_tgl != fs_d) wb_idx <= (wb_idx == 2'd2) ? 2'd0 : wb_idx + 2'd1; end

    // the dummy VIC raster of amiga_core (the still capture's input): 504 dots of 4 clocks, 312 lines
    reg [1:0] dph = 2'd0; reg [8:0] dx = 9'd0, dy = 9'd0;
    always @(posedge sys_clk) begin
        dph <= dph + 2'd1;
        if (dph == 2'd3) begin
            if (dx == 9'd503) begin dx <= 9'd0; dy <= (dy == 9'd311) ? 9'd0 : dy + 9'd1; end
            else dx <= dx + 9'd1;
        end
    end

    // ------------------------------------------------------------------ HDMI raster of row MODE, pixel layer, A/V scan-out
    reg [11:0] hc = 12'd0; reg [10:0] vc = 11'd0;
    always @(posedge pix_clk) begin
        if (hc == HT1) begin hc <= 12'd0; vc <= (vc == VT1) ? 11'd0 : vc + 11'd1; end
        else hc <= hc + 12'd1;
    end
    wire t_de = hc >= XA0 && vc >= YA0;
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
        .clk(pix_clk), .ce(1'b1), .hact(HACT), .vact(VACT), .xact0(XA0), .yact0(YA0),
        .rgb_in(24'd0), .de_in(t_de), .hs_in(1'b0), .vs_in(1'b0), .cx_in(hc), .cy_in(vc),
        .rgb(), .de(), .hs(), .vs(), .cx(), .cy());
    av_rgb #(.PORT(0), .AW(8), .FMT2(1)) avr (
        .cpu_clk(cpu_clk), .r_mode(AV != 0 ? 2'd1 : 2'd0), .r_std(2'd1), .r_col(2'd0),
        .r_ctrl(avc_ctrl), .r_w(avc_w), .r_h(avc_h), .r_stride(avc_stride), .r_front(avc_front), .r_back(avc_back),
        .cfg_tgl(avc_cfg), .front_tgl(avc_fr), .back_tgl(avc_bk),
        .pix_y(dy), .vmode(2'd0),
        .a_rq_tgl(a_rq_tgl), .a_rq_addr(a_rq_addr), .a_rq_stride(a_rq_stride), .a_rq_n(a_rq_n), .a_rq_two(a_rq_two), .a_rq_pair(a_rq_pair),
        .a_done_tgl(a_done_tgl), .ui_clk(ui_clk), .a_we_a(a_we_a), .a_we_b(a_we_b), .a_wa(a_wa), .a_wd(a_wd),
        .clk(sys_clk), .r_o(), .g_o(), .b_o(), .syn_n(), .fb(), .x_hs(), .x_cs(), .x_de(), .x_v60(), .x_rgb());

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
    always @(posedge sys_clk) if (fb.inflight > infl_max) infl_max = fb.inflight;
    always @(posedge ui_clk) begin
        cyc = cyc + 1;
        if (fb.us == 3'd0 && fb.pend != 3'd0 && !fb.fin) ln_t0 = cyc;
        if (fb.fin) begin ln_n = ln_n + 1; ln_sum = ln_sum + (cyc - ln_t0); if (cyc - ln_t0 > ln_max) ln_max = cyc - ln_t0; end
        if (a_valid && !a_ready) put_wait = put_wait + 1;
        if (a_valid && a_ready) words = words + 1;
    end
    // every word the writer hands the arbiter: its red channel is the Denise line it came from (rows 2 k and 2 k + 1 hold window line k, the
    // Denise line skip_y = 10 after the frame's first line fdv), so a word in the wrong row or with another line's data is counted (the last word
    // of a row, window pixels 716-719 = hires 752-755, is the black padding: this raster's line holds 752 pixels after hblank; not checked)
    integer bad_words = 0, wr_words = 0, c_words = 0;
    reg [7:0] wexp;
    reg [26:0] wo; reg [9:0] wrow; reg [7:0] wcol, wline;
    reg [8:0] fdv = 9'd26;
    reg vb_q = 1'b0;                               // T270: a second field starts no buffer (no fs_tgl), so every field start (vblank falling) takes the line too
    always @(posedge sys_clk) begin vb_q <= vblank; if ((fs_tgl != fs_d) || (vb_q && !vblank)) fdv <= dv; end
    always @(posedge ui_clk) if (e_en && e_rdy && e_cmd == 3'b000) begin
        wo = (e_addr - 27'h2000000) % 27'h100000; wrow = wo / 1440; wcol = (wo % 1440) / 8; wline = wrow / 2 + 10 + fdv;
        wr_words = wr_words + 1;
        if (LACE != 0 && wrow[0] != f1) c_words = c_words + 1;     // a correction word (the first field's row, T270 D8)
        // lace: a row of the field's own parity holds its line; the other parity is a correction row: the mean of the field's lines k - 1 and k (k from the row below), line 0 alone
        // red of the field's line k is k + 10 + fdv = W; the mean of W - 1 and W is W - 1. Odd field (rows 2 k + 1): the row above is 2 k, wline = W, so W - 1 (line 0: W); even field (rows 2 k): the row above is 2 k - 1, wline = W - 1
        wexp = (LACE != 0 && wrow[0] != f1 && f1 && wrow != 10'd0) ? wline - 8'd1 : wline;
        if (wcol < 8'd179 && (e_wdf_data[23:16] !== wexp || e_wdf_data[55:48] !== wexp || e_wdf_data[87:80] !== wexp || e_wdf_data[119:112] !== wexp)) begin
            bad_words = bad_words + 1;
            if (bad_words < 5) $display("%0t ns: BAD word addr %h (row %0d col %0d) data %h", $time / 1000, e_addr, wrow, wcol, e_wdf_data);
        end
    end
    // HDMI underruns (pix_layer: a line not in when it starts on screen), A/V lines not in when the window line starts
    integer under = 0, av_late = 0, av_lines = 0; reg ut_d = 1'b0;
    // DBG 1 (T316): per underrun the late line's request, the A/V line in flight then, when its own reads began and landed (ns)
    integer rq_t = 0, rq_av = 0, rq_avleft = 0, st_t = 0, dn_t = 0;
    always @(posedge ui_clk) begin
        if (pxl.rq_edge) begin rq_t = $time / 1000; rq_av = pxl.run && pxl.cur_a; rq_avleft = pxl.rcv_left; st_t = 0; dn_t = 0; end
        if (pxl.nxt && !pxl.rq_edge && (!pxl.run || pxl.cur_a) && pxl.out == 5'd0 && !pxl.v_rd_data_valid) st_t = $time / 1000;
        if (pxl.v_rd_data_valid && pxl.run && !pxl.cur_a && pxl.rcv_left == 8'd1) dn_t = $time / 1000;
    end
    always @(posedge pix_clk) begin
        ut_d <= pxl.under_tgl;
        if (pxl.under_tgl != ut_d) begin
            under = under + 1;
            if (DBG != 0) $display("%0t ns: UNDER %0d at line %0d (m %0d): asked %0d ns ago, A/V line in flight then %0d (%0d words to land), own reads began +%0d ns, landed +%0d ns",
                $time / 1000, under, vc, pxl.m, $time / 1000 - rq_t, rq_av, rq_avleft, st_t ? st_t - rq_t : -1, dn_t ? dn_t - rq_t : -1);
        end
    end
    // T316 (fetch margin): every A/V line lands whole and in order, also across a pause (pix_layer a_res: an HDMI request took the fetcher and
    // the A/V line went on from its word afterwards): word k of a line comes from the line's first address + 8 k, the words follow each other,
    // and the word the fetcher counts as the line's last is word q_n - 1. The reads in flight are matched to their data in order (MIG returns
    // reads in order). Pauses and whole lines are counted; the lines requested too (a two-line request asks for two).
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
    // T316: the layer's place in the frame of the row: the output lines it is on in the last full HDMI frame, the first of them (from the active area's top), its width
    integer g_lines = 0, g_first = -1, g_n = 0, g_f = -1, g_frames = 0;
    always @(posedge pix_clk) if (hc == 12'd100) begin
        if (vc == 11'd0) begin if (g_n) begin g_lines = g_n; g_first = g_f; g_frames = g_frames + 1; end g_n = 0; g_f = -1; end
        else if (pxl.row_on) begin g_n = g_n + 1; if (g_f < 0) g_f = vc - YA0; end
    end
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
        if (fb_over != ov_d) $display("%0t ns: LOST line (Amiga line %0d, overruns %0d, queue %0d)", $time / 1000, dv, fb_over, fb.inflight);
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
        // the layer as the A1200 application sets it for the row and the scale, Smoothing off: buffer 0, 720 x 540 format 2 (1080p Fit: 1440 x 1080 at x 240)
        wr32(12'h084, 32'h04000000);
        wr32(12'h090, {16'd540, 16'd720});
        wr32(12'h094, 32'd2880);
        wr32(12'h098, {LY0, LX0});
        wr32(12'h0A8, {OH, OW});
        wr32(12'h080, 32'h00000005);
        #1000000;
        // start the Amiga at line 28 of its frame, so the window (lines 36 .. 305) comes after a few lines; the HDMI raster 10 lines and the A/V
        // raster 3 lines before the frame start where each takes its settings, so both scan the buffer from the Amiga's first frame on
        @(posedge pix_clk); vc <= VT1 - 11'd9; hc <= 12'd0;
        @(posedge sys_clk); avr.ly <= 9'd0; avr.hc <= 12'd0; dv <= 9'd28; dh <= 11'd0;
        @(posedge sys_clk); run_amiga <= 1'b1;
        wait (amiga_lines >= LINES);
        $display("RESULT load %0d av %0d lines %0d: lost %0d, queue max %0d of 3, writer line avg %0d max %0d ui clk (64 us = 4800), wait/word %0d.%02d | HDMI underruns %0d | A/V late %0d of %0d | DDR2 rd %0d wr %0d turn %0d ref %0d (%0d ui clk) | cmds c %0d e %0d v %0d still %0d urgent %0d | words %0d (correction %0d) bad %0d | DRAM errors %0d",
            LOAD, AV, amiga_lines, fb_over, infl_max, ln_n ? ln_sum / ln_n : 0, ln_max, words ? put_wait / words : 0, words ? (put_wait * 100 / words) % 100 : 0,
            under, av_late, av_lines, d_rd, d_wr, d_turn, d_ref, ncyc, k_c, k_e, k_v, k_vw, urg, wr_words, c_words, bad_words, board.dram.errors);
        $display("LAYER row %0d scale %0s: %0d x %0d at %0d, %0d; frames %0d, the last full one shows the layer on %0d lines from line %0d of %0d", MODE,
            SCALE != 0 ? "Fit" : "Integer", OW, OH, LX0, LY0, g_frames, g_lines, g_first, VACT);
        $display("AVLINES whole %0d of %0d requested, paused by an HDMI line %0d, words out of place %0d", av_whole, av_req, av_pause, av_bad);
        if (bad_words != 0 || av_bad != 0 || (FAIL_ON_LOSS != 0 && (fb_over != 16'd0 || under != 0)))
            $display("FAIL tb_fbload lost %0d underruns %0d A/V words out of place %0d", fb_over, under, av_bad);
        else $display("PASS tb_fbload");
        $finish;
    end
endmodule
