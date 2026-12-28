// How long the DDR2 holds the machine (amiga_ce.st_hold), by cause, under the load of a scrolling game (gen_game.py: a model, no title's code), for both cores (run.sh).
// Everything between the CPU and the DRAM is the core's own: amiga_core (Minimig, the CPU, amiga_mem, amiga_ce, amiga_fb), mig_arb, ddr2_lean (its PHY and the DRAM are
// ddr2_phy_ui.v), pix_layer with the 1080p50 fetches of the picture and av_rgb with the A/V port's. amiga_ce catches up at most 10 percent: a machine held for more is slow.
// The causes are read off amiga_mem's state in every held clock; the sum of the lines is st_hold.
//   parameters: A1200, FASTCFG, FRAMES (measured), PIC (0: no picture reads), LIMIT (held per 1000 clocks, more is a FAIL; 0: none)
`timescale 1ps/1ps
module tb_stall;
    parameter A1200 = 1, FASTCFG = 2, FRAMES = 3, PIC = 1, LIMIT = 0, WARM = 2;
    reg sys_clk = 0, cpu_clk = 0, mclk = 0, pix_clk = 0;
    always #15859 sys_clk = ~sys_clk;                // 31.5278 MHz
    always #10000 cpu_clk = ~cpu_clk;
    always #20350 mclk = ~mclk;
    always #3367  pix_clk = ~pix_clk;                 // 148.5 MHz
    reg sys_rst = 1; integer cyc = 0;
    always @(posedge sys_clk) begin cyc <= cyc + 1; if (cyc == 30) sys_rst <= 0; end

    // ---- the controller, set as the calibration leaves it
    wire ui_clk, ui_rst, calib;
    wire [26:0] app_addr; wire [2:0] app_cmd; wire app_en, app_rdy, app_wdf_wren, app_wdf_rdy;
    wire [127:0] app_wdf_data, app_rd_data; wire [15:0] app_wdf_mask; wire app_rd_valid;
    reg r_we = 0; reg [3:0] r_addr = 0; reg [31:0] r_wdata = 0;
    wire [15:0] dq; wire [1:0] dqs_n, dqs_p;
    ddr2_lean lean (.ddr2_dq(dq), .ddr2_dqs_n(dqs_n), .ddr2_dqs_p(dqs_p), .ddr2_addr(), .ddr2_ba(), .ddr2_ras_n(), .ddr2_cas_n(), .ddr2_we_n(), .ddr2_ck_p(), .ddr2_ck_n(),
        .ddr2_cke(), .ddr2_cs_n(), .ddr2_dm(), .ddr2_odt(), .sys_clk_i(1'b0), .sys_rst(1'b0),
        .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data), .app_wdf_end(app_wdf_wren), .app_wdf_mask(app_wdf_mask),
        .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_end(), .app_rd_data_valid(app_rd_valid),
        .ui_clk(ui_clk), .ui_clk_sync_rst(ui_rst), .init_calib_complete(calib), .r_we(r_we), .r_addr(r_addr), .r_wdata(r_wdata), .r_rdata());
    initial begin
        wait (!ui_rst); repeat (10) @(posedge ui_clk);
        r_we <= 1; r_addr <= 4; r_wdata <= 32'h33; @(posedge ui_clk);
        r_addr <= 1; r_wdata <= 32'h1F; @(posedge ui_clk); r_we <= 0;
    end

    wire [26:0] c_addr, e_addr, v_addr; wire [2:0] c_cmd, e_cmd, v_cmd; wire c_en, e_en, v_en, c_rdy, e_rdy, v_rdy, c_wdf_rdy, c_valid, e_valid, v_valid, v_urgent;
    wire [127:0] c_wdf_data, e_wdf_data, v_wdf_data; wire [15:0] c_wdf_mask, e_wdf_mask, v_wdf_mask; wire c_wdf_wren, e_wdf_wren, v_wdf_wren;
    wire dd_rst = ui_rst | ~calib;
    mig_arb arb (.ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
        .req_tgl(3'b000), .addr(78'd0), .we(3'b000), .wdata(96'd0), .be(12'd0), .done_tgl(), .rdata(), .rdata_line(), .rline0(),
        .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask),
        .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy), .c_rd_data(), .c_rd_data_valid(c_valid),
        .v_addr(v_addr), .v_cmd(v_cmd), .v_en(v_en), .v_rdy(v_rdy), .v_wdf_data(v_wdf_data), .v_wdf_mask(v_wdf_mask), .v_wdf_wren(v_wdf_wren),
        .v_wdf_rdy(), .v_rd_data_valid(v_valid), .v_urgent(v_urgent),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_data_valid(e_valid), .ext_wr_tgl(),
        .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data),
        .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));

    // ---- the core
    reg cw_we = 0; reg [16:0] cw_addr = 0; reg [7:0] cw_wdata = 0; wire cw_ack;
    wire [9:0] pix_x; wire [8:0] pix_y;
    reg [8:0] adiv = 0; always @(posedge mclk) adiv <= adiv + 9'd1;
    amiga_core core (
        .sys_clk(sys_clk), .sys_rst(sys_rst), .cpu_clk(cpu_clk), .mclk(mclk), .ui_clk(ui_clk), .ui_rst(dd_rst), .reset_req(1'b0), .running(), .pause_req(1'b0), .paused(),
        .keys(64'd0), .joy1(5'd0), .joy2(5'd0), .restore(1'b0), .dma_req_tgl(1'b0), .dma_done_tgl(), .dma_rdata(),
        .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask),
        .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy), .c_rd_data(app_rd_data), .c_rd_valid(c_valid),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_valid),
        .pix_color(), .pix_x(pix_x), .pix_y(pix_y), .audio_sample_en(adiv == 9'd0), .audio_l(), .audio_r(),
        .cw_we(cw_we), .cw_re(1'b0), .cw_addr(cw_addr), .cw_wdata(cw_wdata), .cw_rdata(), .cw_ack(cw_ack),
        .cw_irq(), .px_we(), .px_re(), .px_rdata(8'h00), .px_ev_vsync(1'b0), .px_ev_flip(1'b0), .build(32'd0), .ddr_cal(64'd0));
    task cw_write(input [16:0] a, input [7:0] d);
        begin
            @(posedge cpu_clk); cw_we <= 1; cw_addr <= a; cw_wdata <= d;
            @(posedge cpu_clk); cw_we <= 0;
            @(posedge cpu_clk); while (!cw_ack) @(posedge cpu_clk);
        end
    endtask

    // ---- the picture's readers (as cores/amiga1200/sim/fbload/tb_fbload.sv): HDMI 1080p50 at Fit, the A/V port in RGB
    reg [11:0] hc = 0; reg [10:0] vc = 0;
    always @(posedge pix_clk) if (hc == 12'd2639) begin hc <= 0; vc <= (vc == 11'd1124) ? 11'd0 : vc + 11'd1; end else hc <= hc + 12'd1;
    reg px_we = 0; reg [11:0] px_addr = 0; reg [7:0] px_wdata = 0;
    wire [6:0] avc_ctrl; wire [15:0] avc_w, avc_h, avc_stride; wire [31:0] avc_front, avc_back; wire avc_cfg, avc_fr, avc_bk;
    wire a_rq_tgl, a_rq_two, a_rq_pair, a_done_tgl, a_we_a, a_we_b; wire [26:4] a_rq_addr; wire [15:0] a_rq_stride; wire [7:0] a_rq_n; wire [8:0] a_wa; wire [127:0] a_wd;
    pix_layer #(.SMOOTH(1)) pxl (.clk_sys(cpu_clk), .we(px_we), .re(1'b0), .addr(px_addr), .wdata(px_wdata), .rdata(), .ev_vsync(), .ev_flip(),
        .ui_clk(ui_clk), .ui_rst(dd_rst), .v_addr(v_addr), .v_cmd(v_cmd), .v_en(v_en), .v_rdy(v_rdy), .v_wdf_data(v_wdf_data), .v_wdf_mask(v_wdf_mask), .v_wdf_wren(v_wdf_wren),
        .v_rd_data(app_rd_data), .v_rd_data_valid(v_valid), .v_urgent(v_urgent),
        .av_ctrl(avc_ctrl), .av_w(avc_w), .av_h(avc_h), .av_stride(avc_stride), .av_front(avc_front), .av_back(avc_back), .av_cfg_tgl(avc_cfg), .av_front_tgl(avc_fr), .av_back_tgl(avc_bk),
        .a_rq_tgl(a_rq_tgl), .a_rq_addr(a_rq_addr), .a_rq_stride(a_rq_stride), .a_rq_n(a_rq_n), .a_rq_two(a_rq_two), .a_rq_pair(a_rq_pair),
        .a_done_tgl(a_done_tgl), .a_we_a(a_we_a), .a_we_b(a_we_b), .a_wa(a_wa), .a_wd(a_wd),
        .vclk(sys_clk), .pix(4'd0), .px(pix_x), .py(pix_y), .v60(1'b0), .clk(pix_clk), .ce(1'b1), .hact(12'd1920), .vact(11'd1080), .xact0(12'd720), .yact0(11'd45),
        .rgb_in(24'd0), .de_in(hc >= 12'd720 && vc >= 11'd45), .hs_in(1'b0), .vs_in(1'b0), .cx_in(hc), .cy_in(vc), .rgb(), .de(), .hs(), .vs(), .cx(), .cy());
    av_rgb #(.PORT(0), .AW(8), .FMT2(1)) avr (.cpu_clk(cpu_clk), .r_mode(PIC != 0 ? 2'd1 : 2'd0), .r_std(2'd1), .r_col(2'd0),
        .r_ctrl(avc_ctrl), .r_w(avc_w), .r_h(avc_h), .r_stride(avc_stride), .r_front(avc_front), .r_back(avc_back), .cfg_tgl(avc_cfg), .front_tgl(avc_fr), .back_tgl(avc_bk),
        .pix_y(pix_y), .vmode(2'd0), .a_rq_tgl(a_rq_tgl), .a_rq_addr(a_rq_addr), .a_rq_stride(a_rq_stride), .a_rq_n(a_rq_n), .a_rq_two(a_rq_two), .a_rq_pair(a_rq_pair),
        .a_done_tgl(a_done_tgl), .ui_clk(ui_clk), .a_we_a(a_we_a), .a_we_b(a_we_b), .a_wa(a_wa), .a_wd(a_wd),
        .clk(sys_clk), .r_o(), .g_o(), .b_o(), .syn_n(), .fb(), .x_hs(), .x_cs(), .x_de(), .x_v60(), .x_rgb());
    task wr32(input [11:0] a, input [31:0] v);
        integer k;
        begin
            for (k = 0; k < 4; k = k + 1) begin @(posedge cpu_clk); px_we <= 1; px_addr <= {a[11:2], k[1:0]}; px_wdata <= v[8*k +: 8]; end
            @(posedge cpu_clk); px_we <= 0; repeat (4) @(posedge cpu_clk);
        end
    endtask

    // ---- the memory's contents
    localparam [31:0] WIN = 32'h01000000;
    reg [15:0] rom [0:262143];
    reg [31:0] rng = 32'h2468ace1;
    function [31:0] rnd(input dummy); begin rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5); rnd = rng; end endfunction
    integer i;
    initial begin
        #1; $readmemh("rom.hex", rom);
        for (i = 0; i < 524288; i = i + 1) lean.phy.mem[(WIN >> 4) + i] = {rnd(0), rnd(0), rnd(0), rnd(0)};       // 8 MB of random words
        lean.phy.mem[(WIN + 32'h100) >> 4] = 128'd0;                                                     // the program's counter
        for (i = 0; i < 262144; i = i + 1) lean.phy.mem[(WIN + 32'h780000 + 2 * i) >> 4][16 * (i & 7) +: 16] = {rom[i][7:0], rom[i][15:8]};
    end
    function [15:0] peek16(input [23:0] b); reg [127:0] l; begin l = lean.phy.mem[(WIN + b) >> 4]; peek16 = {l[16*b[3:1] +: 8], l[16*b[3:1] + 8 +: 8]}; end endfunction

    // ---- every read against a plain memory: what the chipset and the CPU get at the ticks they take it
    reg [15:0] sh [0:(1 << 22) - 1];
    integer bad = 0, chk = 0, chk2 = 0; reg have = 0, p2h = 0; reg [15:0] want, want2; reg [21:0] wa;
    reg p2rd = 0;
    initial begin #2000; for (i = 0; i < (1 << 22); i = i + 1) sh[i] = peek16(2 * i); end
    always @(posedge sys_clk) if (!core.hold) begin
        if (core.mem.take_chip) begin
            have <= ~core.mem.we & ~core.mem.addr[22]; want <= sh[core.mem.addr[21:0]]; wa <= core.mem.addr[21:0];
            if (core.mem.we) begin if (core.mem.be[1]) sh[core.mem.addr[21:0]][15:8] = core.mem.din[15:8]; if (core.mem.be[0]) sh[core.mem.addr[21:0]][7:0] = core.mem.din[7:0]; end
        end
        if (have && core.ce28 && (core.phase == 2'd0 || core.clk7_en) && !core.m_pend && !core.mem.take_chip) begin
            chk <= chk + 1; if (core.clk7_en) have <= 0;
            if (core.m_dout !== want) begin bad <= bad + 1; if (bad < 5) $display("MISMATCH chip %06x got %04x want %04x at %0t", wa, core.m_dout, want, $time); end
        end
        // the CPU's request as amiga_mem takes it (the CPU's lines may change before the monitor sees the answer)
        if (core.mem.go_p2) begin p_wr <= core.mem.p2_wr; p_be <= core.mem.p2_be; p_din <= core.mem.p2_din; p_a <= core.mem.p2_addr[21:0]; end
        p2rd <= core.p2_ready;
        if (core.p2_ready != p2rd) begin
            n_p2 <= n_p2 + 1;
            if (p_wr) begin if (p_be[1]) sh[p_a][15:8] = p_din[15:8]; if (p_be[0]) sh[p_a][7:0] = p_din[7:0]; end
            else begin
                chk2 <= chk2 + 1; want2 = sh[p_a];
                if (core.p2_dout !== want2) begin bad <= bad + 1; if (bad < 5) $display("MISMATCH fast %06x got %04x want %04x at %0t", p_a, core.p2_dout, want2, $time); end
            end
        end
    end
    reg p_wr = 0; reg [1:0] p_be = 0; reg [15:0] p_din = 0; reg [21:0] p_a = 0;
    integer n_p2 = 0;
    reg [15:0] work = 0; always @(posedge sys_clk) if (core.mem.take_chip && core.mem.we && core.mem.addr == 23'h81) work <= core.mem.din;     // the program's counter at $100

    // ---- the held clocks by cause
    localparam NC = 9;
    integer cause [0:NC-1]; integer kc;
    function string cn(input integer k);
        case (k) 0: cn = "chip read: its own miss"; 1: cn = "chip read: miss, behind a prefetch"; 2: cn = "chip read: miss, behind the CPU's fill"; 3: cn = "chip behind a CPU access that hits (or writes)";
            4: cn = "chip behind a CPU access that misses"; 5: cn = "chip write: queue full"; 6: cn = "chip behind a CPU write: queue full"; 7: cn = "chip read: hit, a clock late"; default: cn = "other"; endcase
    endfunction
    reg meas = 0; integer c0, h0, t0, ticks = 0, r0, m0, w0, pf0, p0, f0, b0, busy = 0, nchip = 0, cpufill = 0;
    wire held = core.ce.block;
`include "causes.svh"
    always @(posedge sys_clk) begin
        if (core.ce28) ticks = ticks + 1;
        if (meas && held) cause[why] = cause[why] + 1;
        if (meas && core.mem.take_chip) nchip = nchip + 1;
    end
    // the DDR2 port: a read from "offered" to "taken" (the arbiter) and from there to its data (controller, queue, DRAM)
    integer t_off = 0, uc = 0, n_rd = 0, w_arb = 0, w_dat = 0, w_min = 999, w_max = 0, rq_t [0:15], rq_w = 0, rq_r = 0, n_v = 0, n_e = 0, n_c = 0; reg c_en_d = 0;
    always @(posedge ui_clk) begin
        uc = uc + 1;
        if (c_en && !c_en_d) t_off = uc;
        c_en_d <= c_en & ~c_rdy;
        if (c_en && c_rdy) begin
            if (meas) begin n_c = n_c + 1; w_arb = w_arb + uc - t_off; end
            if (c_cmd == 3'b001) begin rq_t[rq_w % 16] = uc; rq_w = rq_w + 1; end
        end
        if (c_valid) begin
            if (meas) begin n_rd = n_rd + 1; w_dat = w_dat + uc - rq_t[rq_r % 16]; if (uc - rq_t[rq_r % 16] < w_min) w_min = uc - rq_t[rq_r % 16]; if (uc - rq_t[rq_r % 16] > w_max) w_max = uc - rq_t[rq_r % 16]; end
            rq_r = rq_r + 1;
        end
        if (meas && arb.vid) n_v = n_v + 1;
        if (meas && arb.eng) n_e = n_e + 1;
    end
    integer under = 0; reg ut = 0; always @(posedge pix_clk) begin ut <= pxl.under_tgl; if (meas && ut != pxl.under_tgl) under = under + 1; end

    // the chip bus' own misses by who reads, and whether the line before was read within the last 4000 clocks (a stream the prefetch did not serve) or this very line
    // was read in the last 1.3 million clocks (two frames: it was in the cache once and was thrown out)
    integer mk [0:6][0:2]; integer lt [0:524287]; reg [2:0] own = 0; integer kk; reg [18:0] ml;
    initial begin for (kk = 0; kk < 7; kk = kk + 1) begin mk[kk][0] = 0; mk[kk][1] = 0; mk[kk][2] = 0; end for (kk = 0; kk < 524288; kk = kk + 1) lt[kk] = -9999999; end
    function string on(input integer k); case (k) 0: on = "CPU"; 1: on = "bitplanes"; 2: on = "blitter"; 3: on = "copper"; 4: on = "sprites"; 5: on = "sound"; default: on = "refresh, disk"; endcase endfunction
`define AG core.nm.minimig.AGNUS1
    always @(posedge sys_clk) begin
        if (core.mem.take_chip) own <= `AG.dma_dsk | `AG.dma_ref ? 6 : `AG.dma_aud ? 5 : `AG.dma_bpl ? 1 : `AG.dma_spr ? 4 : `AG.dma_cop ? 3 : `AG.ack_blt ? 2 : 0;
        if (core.mem.st == 3'd1 && !core.mem.r_src && !core.mem.r_we) begin
            ml = core.mem.r_a[21:3];
            if (meas && !core.mem.hit && !core.mem.fill_inflight && !core.mem.cf_full) begin
                kk = (cyc - lt[ml] < 1300000) ? 2 : (cyc - lt[ml - 19'd1] < 4000) ? 1 : 0; mk[own][kk] = mk[own][kk] + 1;
            end
            if (core.mem.hit || !core.mem.fill_inflight) lt[ml] = cyc;
        end
    end

    // +trace=N: the CPU's first N bus cycles
    integer tr_n = 0; initial if (!$value$plusargs("trace=%d", tr_n)) tr_n = 0;
    reg [31:0] tr_a = 0;
    always @(posedge sys_clk) if (tr_n > 0 && !core.hold && core.ce28 && core.nm.cpu_wrapper.cpu_req && core.nm.cpu_wrapper.cpu_addr != tr_a) begin
        tr_a <= core.nm.cpu_wrapper.cpu_addr; tr_n <= tr_n - 1;
        $display("CPU %08x %s ramsel %b", core.nm.cpu_wrapper.cpu_addr, core.nm.cpu_wrapper.wr ? "rd" : "wr", core.nm.cpu_wrapper.ramsel);
    end
    reg fd = 0; integer nf = 0;
    always @(posedge sys_clk) begin fd <= core.fld_tgl; if (core.fld_tgl != fd) begin nf = nf + 1; if (tr_n < 0) $display("frame %0d at %0d us: work %0d, CPU at %08x", nf, $time / 1000000, work, core.nm.cpu_wrapper.cpu_addr); end end
    real clks, held_p;
    integer total;
    initial begin
        for (kc = 0; kc < NC; kc = kc + 1) cause[kc] = 0;
        wait (calib); #1000000;
        cw_write(17'h0A4, A1200 ? 8'h10 : 8'h00); cw_write(17'h0A1, A1200 ? 8'h03 : 8'h04); cw_write(17'h0A5, 8'h04); cw_write(17'h0A2, FASTCFG[7:0]);
        if (PIC != 0) begin
            wr32(12'h084, A1200 ? 32'h04000000 : 32'h01D00000); wr32(12'h090, {16'd540, 16'd720}); wr32(12'h094, A1200 ? 32'd2880 : 32'd1440);
            wr32(12'h098, {16'd0, 16'd240}); wr32(12'h0A8, {16'd1080, 16'd1440}); wr32(12'h080, A1200 ? 32'd5 : 32'd3);
        end
        cw_write(17'h0A0, 8'h00);
        wait (work >= WARM); i = nf; wait (nf != i); @(posedge sys_clk);
        meas = 1; c0 = cyc; h0 = core.ce.st_hold; t0 = ticks; r0 = core.mem.st_reads; m0 = core.mem.st_miss; w0 = core.mem.st_writes; pf0 = core.mem.st_pf; p0 = n_p2; f0 = work;
        i = nf; wait (nf == i + FRAMES); @(posedge sys_clk);
        clks = cyc - c0; held_p = 100.0 * (core.ce.st_hold - h0) / clks;
        $display("held %0.2f %% of %0.0f clocks; the machine at %0.2f of 50.08 frames per second; the CPU's work: %0d of %0d frames", held_p, clks, 50.08 * (ticks - t0) / clks / 0.9, work - f0, FRAMES);
        total = 0;
        for (kc = 0; kc < NC; kc = kc + 1) begin total = total + cause[kc]; if (cause[kc] != 0) $display("  %-48s %6.2f %%", cn(kc), 100.0 * cause[kc] / clks); end
        $display("  chip bus %0d accesses, CPU's RAM port %0d, reads %0d, misses %0d, prefetches %0d, writes %0d, per frame", nchip / FRAMES, (n_p2 - p0) / FRAMES,
            (core.mem.st_reads - r0) / FRAMES, (core.mem.st_miss - m0) / FRAMES, (core.mem.st_pf - pf0) / FRAMES, (core.mem.st_writes - w0) / FRAMES);
        $display("  DDR2 port: %0d reads a frame, %0.2f ui clocks at the arbiter, %0.2f to the data (%0d..%0d); commands a frame: machine %0d, picture written %0d, picture read %0d; HDMI underruns %0d, lines lost %0d",
            n_rd / FRAMES, 1.0 * w_arb / n_c, 1.0 * w_dat / n_rd, w_min, w_max, n_c / FRAMES, n_e / FRAMES, n_v / FRAMES, under, core.fb_over);
        for (kc = 0; kc < 7; kc = kc + 1) if (mk[kc][0] + mk[kc][1] + mk[kc][2] != 0) $display("  chip misses a frame, %-14s a new place %0d, the next line of a stream %0d, a line that was in the cache before %0d", on(kc), mk[kc][0] / FRAMES, mk[kc][1] / FRAMES, mk[kc][2] / FRAMES);
        $display("  data: %0d chip bus and %0d CPU reads compared, %0d wrong", chk, chk2, bad);
        if (total != core.ce.st_hold - h0 && total + 1 != core.ce.st_hold - h0) $display("  (the causes sum to %0d, st_hold to %0d)", total, core.ce.st_hold - h0);
        if (bad != 0 || chk == 0 || (LIMIT != 0 && held_p * 10.0 > LIMIT)) $display("FAIL tb_stall"); else $display("PASS tb_stall");
        $finish;
    end
    initial begin #900000000000.0; $display("FAIL tb_stall timeout: the work counter is at %0d, frames %0d", work, nf); $finish; end
endmodule
