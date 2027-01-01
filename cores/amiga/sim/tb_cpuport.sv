// T409: the Amiga 500's 68000 port: nanomig (fx68k, cpu_wrapper, Minimig) with amiga_mem and a behavioural DDR2 for the fast RAM and amiga_share for the
// shared folder's window, wired as amiga_core.v wires them. The program is a mode of gen_testrom.py (no ROM image). run_cpuport.sh; Verilator.
//   +mode=share   S1: 12 bells of the driver give 12 toggles and 12 answers (an application acknowledges and replies)
//   +mode=onereq  S2: one memory request per strobe period of the fast RAM: reads, word / byte writes (a long is two words), TAS (read and write half)
//   +mode=words   S3: every word the CPU reads from the fast RAM is the one it (or the preload) put there, and every write reaches the memory
//   +fc=1|2 (fast RAM 2 / 4 MB)  +frames=N (words: how long; share, onereq: the latest end)
`timescale 1ns/1ps
module tb_cpuport;
    reg clk = 0, ui_clk = 0, cpu_clk = 0;
    always #15.86 clk = ~clk;
    always #6.667 ui_clk = ~ui_clk;
    always #7.5 cpu_clk = ~cpu_clk;
    reg por = 1, reset = 1, flush = 1;
    integer cyc = 0;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (cyc == 20) por <= 0;
        if (cyc == 900) flush <= 0;
        if (cyc == 1000) reset <= 0;
    end
    string mode; integer fc = 1, maxframes = 20;
    initial begin
        if (!$value$plusargs("mode=%s", mode)) mode = "words";
        void'($value$plusargs("fc=%d", fc));
        void'($value$plusargs("frames=%d", maxframes));
    end

    wire ce28, clk7_en, clk7n_en; wire [1:0] phase;
    wire vblank_o;
    wire [15:0] ram_data; wire [23:1] ram_address; wire n_bhe, n_ble, n_we, n_oe;
    wire fastram_sel, fastram_win, win_ready, p2_ready, m_pend; wire [23:1] fastram_addr; wire fastram_lds, fastram_uds, fastram_wr;
    wire [15:0] fastram_din, m_dout, p2_dout, win_dout;

    // the DDR2 side
    wire ui_rst, calib;
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask; wire c_wdf_wren;
    wire [127:0] app_rd_data; wire app_rd_valid, app_rdy, app_wdf_rdy;
    mig_ui_model #(.MEM_WORDS(1<<20), .RD_LAT(8), .MISS(0), .STALL_PCT(0), .CALIB(100)) ddr (
        .ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
        .app_addr(c_addr), .app_cmd(c_cmd), .app_en(c_en & (c_cmd == 3'b001 | app_wdf_rdy)), .app_rdy(app_rdy),
        .app_wdf_data(c_wdf_data), .app_wdf_mask(c_wdf_mask), .app_wdf_wren(c_wdf_wren & app_rdy),
        .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
    wire c_rdy = app_rdy & ((c_cmd == 3'b001) | app_wdf_rdy);

    amiga_ce ce (.clk(clk), .phase(phase), .pend(m_pend), .pause(1'b0), .ce28(ce28));

    amiga_mem #(.BASE(27'd0)) mem (
        .sys_clk(clk), .sys_rst(por), .flush(flush), .ce28(ce28), .clk7_en(clk7_en),
        .cs(~n_oe | ~n_we), .we(~n_we), .addr(ram_address[23:1]), .be(~{n_bhe, n_ble}), .din(ram_data),
        .dout(m_dout), .pend(m_pend),
        .p2_sel(fastram_sel & ~fastram_win), .p2_wr(fastram_wr), .p2_addr(fastram_addr[22:1]), .p2_be(~{fastram_uds, fastram_lds}),
        .p2_din(fastram_din), .p2_dout(p2_dout), .p2_ready(p2_ready),
        .ui_clk(ui_clk), .ui_rst(ui_rst | ~calib), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(app_wdf_rdy),
        .c_rd_data(app_rd_data), .c_rd_valid(app_rd_valid));

    reg a_we = 0, a_re = 0; reg [13:0] a_a = 0; wire [7:0] a_rdata;
    amiga_share share (.sys_clk(clk), .c_sel(fastram_sel & fastram_win), .c_wr(fastram_wr), .c_addr(fastram_addr[12:1]), .c_be(~{fastram_uds, fastram_lds}),
        .c_din(fastram_din), .c_dout(win_dout), .c_ready(win_ready), .c_busy(), .cpu_clk(cpu_clk), .a_we(a_we), .a_re(a_re), .a_a(a_a), .a_wdata(8'd0), .a_rdata(a_rdata));

    nanomig dut (
        .ce28(ce28), .clk_sys(clk), .reset(reset), .por(por),
        .clk7_en(clk7_en), .clk7n_en(clk7n_en), .clk7_phase(phase), .vblank_o(vblank_o),
        .memory_config(8'h01), .fastram_config(fc[2:0]), .cpu_config(2'b00), .chipset_config(6'b000000),
        .floppy_config(4'b0000), .video_config(4'b0000), .turbo_config(3'b000), .ide_config(6'b100000),
        .rtc_en(1'b0), .rtc_ld(9'd0),
        .mouse_buttons(3'b000), .kbd_mouse_level(1'b0), .kbd_mouse_type(2'b00), .kbd_mouse_data(8'h00),
        .joystick0(11'h000), .cd32pad2_en(1'b0), .joystick1(8'h00), .uart_rx(1'b1),
        .sdc_img_mounted(8'h00), .sdc_img_size(64'd0),
        .sdc_busy(1'b0), .sdc_done(1'b0), .sdc_byte_in_strobe(1'b0), .sdc_byte_addr(9'd0), .sdc_byte_in_data(8'h00),
        .ram_data(ram_data), .ramdata_in(m_dout), .chip48(48'd0), .ram_address(ram_address),
        ._ram_bhe(n_bhe), ._ram_ble(n_ble), ._ram_we(n_we), ._ram_oe(n_oe),
        .fastram_sel(fastram_sel), .fastram_addr(fastram_addr), .fastram_lds(fastram_lds), .fastram_uds(fastram_uds),
        .fastram_dout(fastram_win ? win_dout : p2_dout), .fastram_win(fastram_win), .fastram_dout48(48'd0), .fastram_din(fastram_din), .fastram_wr(fastram_wr),
        .fastram_ready(p2_ready ^ win_ready));

    // the application of the shared folder: looks at the bell every 10 us, acknowledges it, replies 20 us later
    integer served = 0; reg [7:0] st;
    task awr(input [13:0] a); begin @(negedge cpu_clk); a_a = a; a_we = 1; @(negedge cpu_clk); a_we = 0; repeat (6) @(negedge cpu_clk); end endtask
    initial forever begin
        #10000; @(negedge cpu_clk); a_a = 14'h1E0; a_re = 1; @(negedge cpu_clk); a_re = 0; repeat (2) @(negedge cpu_clk); st = a_rdata;
        if (st[0]) begin awr(14'h1E1); #20000; awr(14'h1E2); served = served + 1; end
    end
    integer toggles = 0; reg rq_d = 0;
    always @(posedge clk) begin rq_d <= share.rq; if (rq_d != share.rq) toggles = toggles + 1; end

    // preload: the program in the Kickstart slot (word address 0x3C0000..), a pattern in the 4 MB of fast RAM (and in the shadow); DDR2 byte order
    reg [15:0] sh [0:(1<<21)-1]; reg [1:0] shv [0:(1<<21)-1];      // what the fast RAM from $200000 must hold
    reg [15:0] rom [0:262143];
    integer i;
    initial begin
        $readmemh("rom.hex", rom);
        for (i = 'h100000; i < 'h300000; i = i + 1) begin
            sh[i & 'h1FFFFF] = 16'(i*40503 ^ (i>>7)); shv[i & 'h1FFFFF] = 2'b11;
            ddr.mem[i >> 3][16*(i & 7) +: 16] = {sh[i & 'h1FFFFF][7:0], sh[i & 'h1FFFFF][15:8]};
        end
        for (i = 0; i < 262144; i = i + 1)
            ddr.mem[(22'h3C0000 + i) >> 3][16*((22'h3C0000 + i) & 7) +: 16] = {rom[i][7:0], rom[i][15:8]};
    end
    function [15:0] chip(input integer byteaddr);                  // a word of chip RAM, as the 68000 sees it
        integer w;
        begin w = byteaddr >> 1; chip = {ddr.mem[w >> 3][16*(w & 7) +: 8], ddr.mem[w >> 3][16*(w & 7) + 8 +: 8]}; end
    endfunction

    // the CPU's bus: one "period" lasts while a data strobe is low; TAS has two in one address strobe (read, write)
    wire as_n = dut.cpu_wrapper.as_o;
    wire isz = dut.cpu_wrapper.sel_z2ram;
    wire wr = ~dut.cpu_wrapper.wr_o;
    wire [1:0] be = ~{dut.cpu_wrapper.uds_o, dut.cpu_wrapper.lds_o};
    wire [20:0] sa = dut.cpu_wrapper.cpu_addr_o[21:1];
    wire strobed = !as_n && be != 0 && (isz || fastram_win);

    // S2: the requests (the fast RAM's cache takes one; the window's RAM ends one) from the start of a period to the start of the next
    localparam RD = 0, WW = 1, WU = 2, WL = 3, TR = 4, TW = 5, WIN = 6;
    integer per [0:6], none [0:6], more [0:6];
    initial for (int k = 0; k < 7; k++) begin per[k] = 0; none[k] = 0; more[k] = 0; end
    integer kind = -1, nreq = 0, nthis = 0; reg stb_d = 0, second = 0, wrd = 0, wr_seen = 0;
    task close_period;
        if (kind >= 0) begin
            per[kind]++;
            if (nreq == 0) none[kind]++;
            if (nreq > 1) more[kind]++;
        end
    endtask
    always @(posedge clk) begin
        stb_d <= strobed; wrd <= win_ready;
        if (strobed && !stb_d) begin
            // TAS: a second period under one address strobe, a write: the one before it was its read half
            if (second && wr) kind = TR;
            close_period();
            nreq = 0;
            if (second && wr) kind = TW;
            else kind = fastram_win ? WIN : !wr ? RD : be == 2'b11 ? WW : be == 2'b10 ? WU : WL;
            second = 1;
        end
        if (as_n) second = 0;
        if (mem.go_p2 && !mem.flush) nreq++;
        if (win_ready != wrd) nreq++;
    end

    // S3: reads against the shadow, writes into it; a write is lost when no request of its cycle carried its byte enables
    wire bend = ce28 && dut.cpu_ph2 && dut.cpu_wrapper.cpu_inst_o.busControl.bcComplete && !as_n;
    integer nrd = 0, nwr = 0, badrd = 0, lostw = 0; reg [1:0] gotbe = 0;
    always @(posedge clk) begin
        if (mem.go_p2 && !mem.flush && mem.p2_wr) gotbe = gotbe | mem.p2_be;
        if (bend && isz) begin
            if (wr) begin
                nwr++;
                if ((gotbe & be) != be) begin lostw++; if (lostw <= 4) $display("lost write %06x = %04x be %b", {dut.cpu_wrapper.cpu_addr_o, 1'b0}, dut.cpu_wrapper.cpu_dout_o, be); end
                if (be[1]) begin sh[sa][15:8] = dut.cpu_wrapper.cpu_dout_o[15:8]; shv[sa][1] = 1; end
                if (be[0]) begin sh[sa][7:0] = dut.cpu_wrapper.cpu_dout_o[7:0]; shv[sa][0] = 1; end
            end else begin
                nrd++;
                if ((be[1] && shv[sa][1] && sh[sa][15:8] != dut.cpu_wrapper.cpu_din[15:8]) || (be[0] && shv[sa][0] && sh[sa][7:0] != dut.cpu_wrapper.cpu_din[7:0])) begin
                    badrd++; if (badrd <= 4) $display("bad read %06x got %04x want %04x be %b", {dut.cpu_wrapper.cpu_addr_o, 1'b0}, dut.cpu_wrapper.cpu_din, sh[sa], be);
                end
            end
        end
        if (ce28 && as_n) gotbe = 0;
    end

    // the end and the verdict
    integer frames = 0; reg vb_d = 1;
    task verdict(input ok, input string what);
        begin $display("%s tb_cpuport %s fc=%0d: %s", ok ? "PASS" : "FAIL", mode, fc, what); $finish; end
    endtask
    always @(posedge clk) if (ce28) begin
        vb_d <= vblank_o;
        if (vb_d && !vblank_o) begin
            frames++;
            if (mode == "words") begin
                if (frames >= maxframes)
                    verdict(badrd == 0 && lostw == 0 && nrd > 100000,
                        $sformatf("%0d reads, %0d wrong; %0d writes, %0d lost (%0d frames)", nrd, badrd, nwr, lostw, frames));
            end else if (chip('h120) == 16'hD07E || frames >= maxframes) begin
                close_period(); kind = -1;
                if (mode == "share")
                    verdict(chip('h120) == 16'hD07E && chip('h102) == 12 && toggles == 12 && served == 12 && chip('h104) == 12 && chip('h106) == 0,
                        $sformatf("%0d bells written, %0d toggles, %0d requests seen, %0d answered, %0d timed out; window: %0d cycles, %0d with no access, %0d with more",
                            chip('h102), toggles, served, chip('h104), chip('h106), per[WIN], none[WIN], more[WIN]));
                else begin
                    bit ok; ok = chip('h120) == 16'hD07E && chip('h104) == 0 && chip('h106) == 0;
                    for (int k = RD; k <= TW; k++) ok = ok && per[k] > 0 && none[k] == 0 && more[k] == 0;
                    $display("onereq cycles/without a request/with two or more: read %0d/%0d/%0d, word write %0d/%0d/%0d, upper byte %0d/%0d/%0d, lower byte %0d/%0d/%0d, TAS read %0d/%0d/%0d, TAS write %0d/%0d/%0d",
                        per[RD], none[RD], more[RD], per[WW], none[WW], more[WW], per[WU], none[WU], more[WU], per[WL], none[WL], more[WL],
                        per[TR], none[TR], more[TR], per[TW], none[TW], more[TW]);
                    verdict(ok, $sformatf("%0d periods, %0d without a request, %0d with two or more; wrong values %0d",
                        per[RD]+per[WW]+per[WU]+per[WL]+per[TR]+per[TW], none[RD]+none[WW]+none[WU]+none[WL]+none[TR]+none[TW],
                        more[RD]+more[WW]+more[WU]+more[WL]+more[TR]+more[TW], {chip('h104), chip('h106)}));
                end
            end
        end
    end
    initial begin #1200000000; $display("FAIL tb_cpuport %s: timeout, %0d frames", mode, frames); $finish; end
endmodule
