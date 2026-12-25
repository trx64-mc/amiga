// T85: amiga_sdc (sector service) + amiga_eport on the real mig_arb and the DDR2 model, driven the way
// paula_floppy.v and nanomig.v's IDE drive the MCU's sd_card.v: floppy read and write, hard disk read and write
// through the mailbox, mount announcements, the dirty log.
// T317 P1 (#232): the hard disk mailbox runs through the Amiga's real amiga_regs (cpu_clk) and the application is a model of coreapp/src/sectors.cc
// serve_one (status, LBA, staging sector, DONE = status & done_tag_mask of cores/amiga/app/desc.toml). The A1200 has its own copy of this bench
// (cores/amiga1200/sim/sdc/tb_sdc.sv: its amiga_regs has the display and crop windows).
// T317 H2: a reset that gives up a hard disk request while the application still serves it; the late DONE must not answer the next request (cases H2 a-c).
`timescale 1ns/1ps
module tb_sdc;
    // T102 D1: the size register in bytes (HDFSECT 0, the Amiga core) or in sectors (1, the A1200 core); what the machine must be told
    parameter HDFSECT = 0;
    parameter [31:0] HSIZE_REG = 32'd4194304;
    parameter [63:0] HSIZE_BYTES = 64'd4194304;
    parameter [31:0] HSIZE2_REG = 32'd2097152;   // T295: HD2 (slot 6), a different size from HD0 (in the unit HDFSECT says)
    parameter [31:0] HLBA_LAST = 32'd8191;       // the last sector the image has
    parameter [7:0] DONE_MASK = 8'hF0;           // cores/amiga/app/desc.toml [sector_media] done_tag_mask
    reg sys_clk = 0, ui_clk = 0, cpu_clk = 0;
    always #15.86 sys_clk = ~sys_clk;
    always #6.667 ui_clk = ~ui_clk;
    always #5.3 cpu_clk = ~cpu_clk;
    reg sys_rst = 1;
    integer cyc = 0;
    always @(posedge sys_clk) begin cyc <= cyc + 1; if (cyc == 30) sys_rst <= 0; end
    // ce28: 9 of 10
    reg ce28 = 1; reg [3:0] n10 = 0; reg ce_hold = 0;      // ce_hold: the machine held (Freeze)
    always @(posedge sys_clk) begin n10 <= (n10 == 9) ? 0 : n10 + 1; ce28 <= (n10 != 3) && !ce_hold; end

    wire ui_rst_m, calib;
    wire [26:0] app_addr; wire [2:0] app_cmd; wire app_en, app_rdy, app_wdf_wren, app_wdf_rdy;
    wire [127:0] app_wdf_data, app_rd_data; wire [15:0] app_wdf_mask; wire app_rd_valid;
    mig_ui_model #(.MEM_WORDS(1<<20), .RD_LAT(8), .MISS(0), .STALL_PCT(5), .CALIB(100)) ddr (
        .ui_clk(ui_clk), .ui_rst(ui_rst_m), .calib_done(calib), .app_addr(app_addr), .app_cmd(app_cmd),
        .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data), .app_wdf_mask(app_wdf_mask),
        .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en, e_rdy, e_valid; wire [127:0] e_wdf_data, c_rd; wire [15:0] e_wdf_mask; wire e_wdf_wren;
    mig_arb arb (.ui_clk(ui_clk), .ui_rst(ui_rst_m), .calib_done(calib),
        .req_tgl(3'b000), .addr(78'd0), .we(3'b000), .wdata(96'd0), .be(12'd0), .done_tgl(), .rdata(), .rdata_line(),
        .c_addr(27'd0), .c_cmd(3'b001), .c_en(1'b0), .c_rdy(), .c_wdf_data(128'd0), .c_wdf_mask(16'd0), .c_wdf_wren(1'b0),
        .c_wdf_rdy(), .c_rd_data(c_rd), .c_rd_data_valid(),
        .v_addr(27'd0), .v_cmd(3'b001), .v_en(1'b0), .v_rdy(), .v_wdf_data(128'd0), .v_wdf_mask(16'd0), .v_wdf_wren(1'b0),
        .v_wdf_rdy(), .v_rd_data_valid(), .v_urgent(1'b0),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_data_valid(e_valid),
        .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data),
        .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data),
        .app_rd_data_valid(app_rd_valid));

    wire b_valid, b_we, b_ready; wire [26:0] b_addr; wire [127:0] b_data, b_rdata;
    amiga_eport eport (.ui_clk(ui_clk), .ui_rst(ui_rst_m | ~calib), .a_valid(1'b0), .a_addr(27'd0), .a_data(128'd0), .a_mask(16'd0), .a_ready(),
        .b_valid(b_valid), .b_we(b_we), .b_addr(b_addr), .b_data(b_data), .b_ready(b_ready), .b_rdata(b_rdata),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_valid), .rd_data(c_rd));

    reg flush = 0;
    wire [7:0] mounted; wire [63:0] img_size; reg [7:0] sdc_rd = 0, sdc_wr = 0; reg [31:0] sdc_sector = 0;
    wire busy, done, bstrobe; wire [8:0] baddr; wire [7:0] bin; reg [7:0] bout = 0;
    reg [3:0] adf_tgl = 0, adf_pres = 0; reg [2:0] hdf_tgl = 0, hdf_pres = 0;
    wire dirty_wr; wire [9:0] dirty_val; wire mb_tgl, mb_we; wire [1:0] mb_drv; wire [31:0] mb_lba;
    wire [3:0] mb_tag, r_mbtag; wire r_mbdone;
    // amiga_core.v: the DONE toggle of amiga_regs crosses into sys_clk through three flops (mbd_s) before amiga_sdc's own synchroniser
    reg [2:0] mbd_s = 3'b000;
    always @(posedge sys_clk) mbd_s <= {mbd_s[1:0], r_mbdone};
    amiga_sdc #(.WIN_W(27'd0), .HDF_SECT(HDFSECT)) sdc (
        .sys_clk(sys_clk), .sys_rst(sys_rst), .ce28(ce28), .flush(flush),
        .sdc_img_mounted(mounted), .sdc_img_size(img_size), .sdc_rd(sdc_rd), .sdc_wr(sdc_wr), .sdc_sector(sdc_sector),
        .sdc_busy(busy), .sdc_done(done), .sdc_byte_in_strobe(bstrobe), .sdc_byte_addr(baddr), .sdc_byte_in_data(bin),
        .sdc_byte_out_data(bout),
        .adf_mount_tgl(adf_tgl), .adf_present(adf_pres), .hdf_mount_tgl(hdf_tgl), .hdf_present(hdf_pres),
        .hdf_size0(HSIZE_REG), .hdf_size1(32'd0), .hdf_size2(HSIZE2_REG), .dirty_wr(dirty_wr), .dirty_val(dirty_val),
        .mb_req_tgl(mb_tgl), .mb_req_we(mb_we), .mb_req_drv(mb_drv), .mb_req_lba(mb_lba), .mb_done_tgl(mbd_s[2]),
        .mb_req_tag(mb_tag),
        .mb_done_tag(r_mbtag),
        .busy_o(), .quiet(),
        .ui_clk(ui_clk), .ui_rst(ui_rst_m | ~calib), .b_valid(b_valid), .b_we(b_we), .b_addr(b_addr), .b_data(b_data),
        .b_ready(b_ready), .b_rdata(b_rdata));

    // the application's side of the mailbox: the Amiga's register block on cpu_clk
    reg cw_we = 0, cw_re = 0; reg [16:0] cw_addr = 0; reg [7:0] cw_wdata = 0; wire [7:0] cw_rdata;
    amiga_regs #(.HDF_SECT(HDFSECT)) regs (.clk(cpu_clk), .we(cw_we), .re(cw_re), .addr(cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(), .irq(),
        .build(32'd0), .ddr_cal(64'd0), .px_we(), .px_re(), .px_rdata(8'd0), .ev_vsync(1'b0), .ev_flip(1'b0), .rtc_loaded(1'b0), .rk_room(1'b1),
        .mb_done_tgl(r_mbdone),
        .mb_done_tag(r_mbtag),
        .status(8'd0), .frame_start_tgl(1'b0), .frame_start_buf(2'd0), .frame_done_tgl(1'b0), .frame_done_buf(2'd0), .frames(16'd0), .overruns(16'd0), .stat_val(32'd0),
        .mb_req_tgl(mb_tgl), .mb_req_we(mb_we), .mb_req_drv(mb_drv), .mb_req_lba(mb_lba),
        .mb_req_tag(mb_tag),
        .dlog_empty(1'b1), .dlog_head(10'd0), .dlog_ovf(1'b0), .dlog_pop(), .fb_free());
    task cw_wr(input [11:0] off, input [7:0] d);
        begin @(posedge cpu_clk); cw_we <= 1'b1; cw_addr <= {5'd0, off}; cw_wdata <= d; @(posedge cpu_clk); cw_we <= 1'b0; @(posedge cpu_clk); @(posedge cpu_clk); end
    endtask
    task cw_rd(input [11:0] off, output [7:0] d);
        begin @(posedge cpu_clk); cw_re <= 1'b1; cw_addr <= {5'd0, off}; @(posedge cpu_clk); cw_re <= 1'b0; @(posedge cpu_clk); @(posedge cpu_clk); d = cw_rdata; end
    endtask

    // byte access to the DDR2 window (offsets in bytes; the model index is the burst number, window = 16 MB)
    function [7:0] mem8(input [23:0] off);
        mem8 = ddr.mem[off >> 4][8*(off & 15) +: 8];
    endfunction
    task poke8(input [23:0] off, input [7:0] v);
        begin ddr.mem[off >> 4][8*(off & 15) +: 8] = v; end
    endtask
    function [7:0] pat(input integer drv, input integer sec, input integer i);
        pat = (drv * 37 + sec * 11 + i * 3 + (i >> 4)) & 8'hFF;
    endfunction
    // what the hard disk images hold: unit u, sector lba, byte i
    function [7:0] hd_pat(input integer u, input [31:0] lba, input integer i);
        hd_pat = (u * 71 + lba[7:0] * 13 + lba[15:8] * 5 + lba[23:16] + i * 7 + (i >> 5)) & 8'hFF;
    endfunction

    integer errors = 0;
    task check(input cond, input [8*112-1:0] what);
        begin if (!cond) begin errors = errors + 1; $display("FAIL: %0s", what); end else $display("ok  : %0s", what); end
    endtask

    // the Minimig's side of a read collects the sector into got[]; seen_done = the Minimig saw sdc_done
    reg [7:0] got [0:511]; integer ngot;
    reg seen_done;

    // ---- the application (coreapp/src/sectors.cc serve_one): the status read at the start names the request, the DONE write carries
    // status & done_tag_mask back; a read puts the image's sector into the staging sector, a write takes the staging sector into the image
    reg [7:0] wdisk [0:511]; integer nwrites = 0; reg [1:0] w_unit = 0; reg [31:0] w_lba = 0;
    task app_take(output [7:0] st, output [31:0] lba);
        reg [7:0] b; integer k;
        begin
            cw_rd(12'h1A0, st);
            lba = 32'd0;
            for (k = 3; k >= 0; k = k - 1) begin cw_rd(12'h1A4 + k, b); lba = (lba << 8) | b; end
        end
    endtask
    task app_answer(input [7:0] st, input [31:0] lba);
        integer k;
        begin
            if (st[1]) begin
                for (k = 0; k < 512; k = k + 1) wdisk[k] = mem8(24'hC80000 + k);
                w_unit = st[3:2]; w_lba = lba; nwrites = nwrites + 1;
            end else
                for (k = 0; k < 512; k = k + 1) poke8(24'hC80000 + k, hd_pat(st[3:2], lba, k));
            cw_wr(12'h1A8, st & DONE_MASK);
        end
    endtask
    // sec_service: serve while a request is pending
    task app_poll;
        reg [7:0] st; reg [31:0] lba; reg more;
        begin
            more = 1'b1;
            while (more) begin
                app_take(st, lba);
                if (st[0]) app_answer(st, lba); else more = 1'b0;
            end
        end
    endtask
    task app_wait_pending(output [7:0] st, output [31:0] lba);
        begin
            st = 8'd0;
            while (!st[0]) begin #200; app_take(st, lba); end
        end
    endtask
    // the service period of the poll, until the machine's sector is through
    task app_until_done;
        begin
            #500;
            while (!seen_done) begin app_poll; #2000; end
        end
    endtask

    // the Minimig's side of a read: request, wait for busy, collect 512 bytes
    always @(posedge sys_clk) if (ce28) begin
        if (bstrobe) begin got[baddr] <= bin; ngot <= ngot + 1; end
        if (done) seen_done <= 1;
    end
    task do_read(input integer idx, input integer sec);
        begin
            ngot = 0; seen_done = 0;
            @(posedge sys_clk); sdc_sector <= sec; sdc_rd[idx] <= 1;
            while (!busy) @(posedge sys_clk);
            sdc_rd <= 0;
            while (!seen_done) @(posedge sys_clk);
            repeat (4) @(posedge sys_clk);
        end
    endtask
    // a write: the Minimig answers byte requests: data for baddr appears 1 tick after the address changed
    reg [8:0] wlast = 0;
    always @(posedge sys_clk) if (ce28) bout <= (baddr * 5 + 9) & 8'hFF;
    task do_write(input integer idx, input integer sec);
        begin
            seen_done = 0;
            @(posedge sys_clk); sdc_sector <= sec; sdc_wr[idx] <= 1;
            while (!busy) @(posedge sys_clk);
            sdc_wr <= 0;
            while (!seen_done) @(posedge sys_clk);
            repeat (4) @(posedge sys_clk);
        end
    endtask
    // a hard disk request that a reset gives up: posted, the application has read its status (it serves it), then the machine resets
    task given_up_read(input integer idx, input integer sec, output [7:0] st, output [31:0] lba);
        begin
            ngot = 0; seen_done = 0;
            @(posedge sys_clk); sdc_sector <= sec; sdc_rd[idx] <= 1;
            while (!busy) @(posedge sys_clk);
            sdc_rd <= 0;
            app_wait_pending(st, lba);
            flush = 1; repeat (30) @(posedge sys_clk); flush = 0;
            #20000;
        end
    endtask

    integer wrap_n, wrap_bad;
    integer i, bad, nmount = 0, ndirty = 0; reg [9:0] dv;
    // how many of the 512 bytes the Minimig got are the given sector of HD0 (what was left in the staging sector)
    task stale_of(input [31:0] sec);
        integer k, n;
        begin
            n = 0; for (k = 0; k < 512; k = k + 1) if (got[k] === hd_pat(0, sec, k)) n = n + 1;
            $display("      %0d of 512 bytes wrong, %0d bytes are lba %0d's sector", bad, n, sec);
        end
    endtask
    reg [7:0] st; reg [31:0] lba;
    always @(posedge sys_clk) begin if (|mounted) nmount <= nmount + 1; end
    // events captured
    reg [63:0] last_size;
    always @(posedge sys_clk) if (|mounted) last_size <= img_size;
    reg seen6 = 0; always @(posedge sys_clk) if (mounted[6]) seen6 <= 1'b1;
    // announcements counted by their rising edge, per drive bit
    reg [7:0] mounted_d = 0; integer nev1 = 0, nev4 = 0;
    always @(posedge sys_clk) begin mounted_d <= mounted; if (mounted[1] && !mounted_d[1]) nev1 <= nev1 + 1; if (mounted[4] && !mounted_d[4]) nev4 <= nev4 + 1; end
    always @(posedge sys_clk) if (dirty_wr) begin ndirty <= ndirty + 1; dv <= dirty_val; end

    initial begin
        #20000;
        begin : fill_all
            integer d, s, k;
            for (d = 0; d < 4; d = d + 1) for (s = 0; s < 40; s = s + 1) for (k = 0; k < 512; k = k + 1)
                poke8(24'h900000 + d * 24'hE0000 + s * 512 + k, pat(d, s, k));
        end
        #50000;
        // mount announcement
        adf_pres[0] = 1; adf_tgl[0] = ~adf_tgl[0];
        #3000; check(nmount > 0 && last_size == 64'd901120, "mount of DF0 announced with 901120 bytes");
        // T85 disk change: the application mounts from the Freeze menu, the machine is held (ce28 low): MOUNT 0, fill, MOUNT 1 are two toggles.
        // Held, nothing is announced; running again, the drive is announced once, with the last state (present, 901120 bytes). Same for a hard disk.
        ce_hold = 1; #2000;
        adf_pres[1] = 0; adf_tgl[1] = ~adf_tgl[1]; #3000;
        adf_pres[1] = 1; adf_tgl[1] = ~adf_tgl[1]; #3000;
        hdf_pres[0] = 0; hdf_tgl[0] = ~hdf_tgl[0]; #3000;
        hdf_pres[0] = 1; hdf_tgl[0] = ~hdf_tgl[0]; #3000;
        check(nev1 == 0 && nev4 == 0, "held: nothing is announced while ce28 stands");
        ce_hold = 0; #5000;
        check(nev1 == 1, "Freeze: DF1 eject + mount in one hold is announced once");
        check(nev4 == 1, "Freeze: HD0 eject + mount in one hold is announced once");
        check(adf_pres[1] === 1'b1 && mounted === 8'd0, "the announcement is a pulse, not a level");
        // a reset in the middle of a sector: the next sector must not be assembled from what the aborted one left behind
        ngot = 0; seen_done = 0;
        @(posedge sys_clk); sdc_sector <= 3; sdc_rd[2] <= 1;
        while (!busy) @(posedge sys_clk);
        sdc_rd <= 0;
        while (ngot < 100) @(posedge sys_clk);
        flush = 1; repeat (30) @(posedge sys_clk); flush = 0;
        #20000;
        do_read(2, 9);
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== pat(2, 9, i)) bad = bad + 1;
        check(ngot == 512 && bad == 0, "after a reset in mid-sector the next sector is right (nothing left over)");
        // floppy read: drive 2, sector 17
        do_read(2, 17);
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== pat(2, 17, i)) bad = bad + 1;
        check(ngot == 512 && bad == 0, "floppy read DF2 sector 17: 512 bytes, all right");
        do_read(0, 0);
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== pat(0, 0, i)) bad = bad + 1;
        check(ngot == 512 && bad == 0, "floppy read DF0 sector 0");
        // floppy write: drive 1, sector 25 (track 2)
        do_write(1, 25);
        #20000;
        bad = 0; for (i = 0; i < 512; i = i + 1) if (mem8(24'h900000 + 1 * 24'hE0000 + 25 * 512 + i) !== ((i * 5 + 9) & 8'hFF)) bad = bad + 1;
        check(bad == 0, "floppy write DF1 sector 25 landed in the DDR2 image");
        check(ndirty == 1 && dv == {2'd1, 8'd2}, "dirty log: drive 1 track 2");
        // an unaffected neighbour sector
        check(mem8(24'h900000 + 1 * 24'hE0000 + 26 * 512 + 5) === pat(1, 26, 5), "neighbour sector untouched");
        // hard disk: mount, read sector 7 through the mailbox
        hdf_pres[0] = 1; hdf_tgl[0] = ~hdf_tgl[0];
        #3000; check(last_size == HSIZE_BYTES, "mount of HD0 announced with its size in bytes");
        fork
            do_read(4, 7);
            begin : app_side
                app_wait_pending(st, lba);
                check(st[1] == 0 && st[3:2] == 0 && lba == 7, "mailbox: read request drive 0 lba 7");
                app_answer(st, lba);
            end
        join
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== hd_pat(0, 7, i)) bad = bad + 1;
        check(ngot == 512 && bad == 0, "HDF read through the mailbox: 512 bytes from the staging sector");
        // hard disk write, drive 1 sector 99
        fork
            do_write(5, 99);
            begin : app_side2
                app_wait_pending(st, lba);
                check(st[1] == 1 && st[3:2] == 1 && lba == 99, "mailbox: write request drive 1 lba 99");
                bad = 0; for (i = 0; i < 512; i = i + 1) if (mem8(24'hC80000 + i) !== ((i * 5 + 9) & 8'hFF)) bad = bad + 1;
                check(bad == 0, "the staging sector holds the written data when the request is posted");
                app_answer(st, lba);
            end
        join
        // the last sector of the image: the LBA that reaches the application is the sector number, 32 bit, whatever the size
        fork
            do_read(4, HLBA_LAST);
            begin : app_side3
                app_wait_pending(st, lba);
                check(st[1] == 0 && st[3:2] == 0 && lba == HLBA_LAST, "mailbox: read request for the last sector of the image");
                app_answer(st, lba);
            end
        join
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== hd_pat(0, HLBA_LAST, i)) bad = bad + 1;
        check(ngot == 512 && bad == 0, "HDF read of the last sector: 512 bytes from the staging sector");
        // T295: the third hard disk, slot 6: announced with its own size, its mailbox requests carry drive 2
        hdf_pres[2] = 1; hdf_tgl[2] = ~hdf_tgl[2];
        #3000; check(last_size == (HDFSECT ? {32'd0, HSIZE2_REG} * 64'd512 : {32'd0, HSIZE2_REG}), "mount of HD2 announced with its size");
        check(seen6, "mount of HD2 announced on slot 6");
        fork
            do_read(6, 11);
            begin : app_side4
                app_wait_pending(st, lba);
                check(st[1] == 0 && st[3:2] == 2 && lba == 11, "mailbox: read request drive 2 lba 11");
                app_answer(st, lba);
            end
        join
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== hd_pat(2, 11, i)) bad = bad + 1;
        check(ngot == 512 && bad == 0, "HD2 read through the mailbox: 512 bytes from the staging sector");
        fork
            do_write(6, 21);
            begin : app_side5
                app_wait_pending(st, lba);
                check(st[1] == 1 && st[3:2] == 2 && lba == 21, "mailbox: write request drive 2 lba 21");
                bad = 0; for (i = 0; i < 512; i = i + 1) if (mem8(24'hC80000 + i) !== ((i * 5 + 9) & 8'hFF)) bad = bad + 1;
                check(bad == 0, "HD2: the staging sector holds the written data when the request is posted");
                app_answer(st, lba);
            end
        join
        // HD0 and HD1 still answer as drives 0 and 1 after HD2 was used
        fork
            do_read(5, 3);
            begin : app_side6
                app_wait_pending(st, lba);
                check(st[1] == 0 && st[3:2] == 1 && lba == 3, "mailbox: read request drive 1 lba 3 after HD2");
                app_answer(st, lba);
            end
        join
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== hd_pat(1, 3, i)) bad = bad + 1;
        check(ngot == 512 && bad == 0, "HD1 read after HD2: 512 bytes");

        // ---- T317 H2: a reset gives up a hard disk read the application is serving; its late DONE must not answer the next request
        // (a) the late DONE comes while the machine is idle after the reset, then the machine reads the next sector
        given_up_read(4, 40, st, lba);
        check(st[0] && !st[1] && lba == 40, "H2 a: the read of HD0 lba 40 is posted, the application has it, the machine resets");
        app_answer(st, lba);                                    // the late answer: lba 40 in the staging sector, DONE
        #20000;
        cw_rd(12'h1A0, st);
        check(!st[0], "H2 a: after the late DONE nothing is pending");
        fork
            do_read(4, 41);
            app_until_done;
        join
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== hd_pat(0, 41, i)) bad = bad + 1;
        stale_of(40);
        check(ngot == 512 && bad == 0, "H2 a: the next read gets lba 41, not the staging sector of the read given up");
        // the one after it too (a DONE taken for the wrong request leaves the next one answered early as well)
        fork
            do_read(4, 42);
            app_until_done;
        join
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== hd_pat(0, 42, i)) bad = bad + 1;
        stale_of(41);
        check(ngot == 512 && bad == 0, "H2 a: and the read after that gets lba 42");
        // (b) the machine posts its next read while the application still serves the one given up
        given_up_read(4, 50, st, lba);
        check(st[0] && !st[1] && lba == 50, "H2 b: the read of HD0 lba 50 is posted, the application has it, the machine resets");
        fork
            do_read(4, 51);
            begin : late_b
                #30000;
                app_answer(st, lba);                            // the late answer arrives after the machine asked for lba 51
                app_until_done;
            end
        join
        bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== hd_pat(0, 51, i)) bad = bad + 1;
        stale_of(50);
        check(ngot == 512 && bad == 0, "H2 b: the read posted after the reset gets lba 51, not lba 50");
        #20000; cw_rd(12'h1A0, st);
        check(!st[0], "H2 b: nothing is left pending");
        // (c) the machine's first request after the reset is a write, while the application still serves the read given up:
        // the staging sector must not be shared (the application's late read data would be written to the image as the machine's)
        given_up_read(4, 60, st, lba);
        check(st[0] && !st[1] && lba == 60, "H2 c: the read of HD0 lba 60 is posted, the application has it, the machine resets");
        for (i = 0; i < 512; i = i + 1) wdisk[i] = 8'h00;
        i = nwrites;
        fork
            do_write(4, 61);
            begin : late_c
                #150000;                                        // the write's 512 bytes are collected by now
                app_answer(st, lba);
                app_until_done;
            end
        join
        #20000;
        check(nwrites == i + 1 && w_unit == 0 && w_lba == 61, "H2 c: the write of HD0 lba 61 reaches the application");
        bad = 0; for (i = 0; i < 512; i = i + 1) if (wdisk[i] !== ((i * 5 + 9) & 8'hFF)) bad = bad + 1;
        check(bad == 0, "H2 c: the image gets the machine's data for lba 61, not the read data of lba 60");
        cw_rd(12'h1A0, st);
        check(!st[0], "H2 c: nothing is left pending");
        // the 4-bit request tag wraps 15 -> 0: 40 reads in a row, each answered with its own request's sector
        wrap_bad = 0;
        for (wrap_n = 0; wrap_n < 40; wrap_n = wrap_n + 1) begin
            fork
                do_read(4, 200 + wrap_n);
                app_until_done;
            join
            bad = 0; for (i = 0; i < 512; i = i + 1) if (got[i] !== hd_pat(0, 200 + wrap_n, i)) bad = bad + 1;
            if (ngot != 512 || bad != 0) wrap_bad = wrap_bad + 1;
        end
        check(wrap_bad == 0, "H2 tag wrap: 40 reads in a row (the tag passes 15 -> 0 twice), each gets its own lba's sector");
        #5000;
        $display("PASS tb_sdc errors=%0d", errors);
        $finish;
    end
    initial begin #300000000; $display("FAIL timeout"); $finish; end
endmodule
