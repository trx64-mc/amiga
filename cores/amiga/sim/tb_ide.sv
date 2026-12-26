// T370: the IDE engine of nanomig.v (its own text, taken out by run_ide.sh: ide_engine.vh) with gayle.v and ide.v, driven on the Amiga's bus with the commands lide.device sends (vendor/lide/ata.c),
// on a model of the sector service (amiga_sdc.v: its ticks and signals). Three disks as arrays; every word read is compared, and at the end every sector of every disk.
//   HD0 channel 0 master, 32 cylinders, 4 heads, 16 sectors; HD2 channel 1 master, 16, 2, 32; no slave.
`timescale 1ns/1ps
module tb_ide;
    reg clk_sys = 0; always #15.86 clk_sys = ~clk_sys;
    integer cyc = 0; always @(posedge clk_sys) cyc <= cyc + 1;
    reg ce28 = 1; always @(negedge clk_sys) ce28 <= cyc % 9 != 4;
    reg reset = 1, por = 1, g_reset = 1;

    // ---- what the engine's text names
    reg [7:0] sdc_img_mounted = 0; reg [63:0] sdc_img_size = 0;
    wire [7:0] sdc_rd, sdc_wr; assign sdc_rd[3:0] = 0; assign sdc_wr[3:0] = 0;
    wire [31:0] sdc_sector, sdc_sector_fdc = 0;
    reg sdc_busy = 0, sdc_done = 0, sdc_byte_in_strobe = 0; reg [8:0] sdc_byte_addr = 0; reg [7:0] sdc_byte_in_data = 0;
    wire [7:0] sdc_byte_out_data, sdc_byte_out_data_fdc = 0; wire sdc_busy_fdc;
`include "ide_engine.vh"

    reg [23:1] addr = 0; reg [15:0] din = 0; wire [15:0] dout; reg rd = 0, wr = 0; wire nrdy;
    wire sel_ide = addr[23:16] == 8'hDA;
    gayle gay (.ce28(ce28), .clk(clk_sys), .reset(g_reset), .addr(addr), .data_in(din), .data_out(dout), .rd(rd), .wr(wr), .sel_ide(sel_ide), .sel_gayle(1'b0), .irq(), .nrdy(nrdy), .longword(1'b0),
        .ide_req(ide_request), .ide_address(ide_address), .ide_write(ide_write), .ide_writedata(ide_writedata), .ide_read(ide_read), .ide_readdata(ide_readdata), .led());

    // ---- the disks and the sector service
    localparam SECS = 2048;
    reg [7:0] disk [0:3][0:SECS*512-1], want [0:3][0:SECS*512-1];
    integer nw = 0, nr = 0, bad = 0, checks = 0;
    integer st = 0, w = 0, n = 0, u = 0, lba = 0; reg we = 0;
    always @(posedge clk_sys) if (ce28) begin
        sdc_done <= 0; sdc_byte_in_strobe <= 0;
        case (st)
        0: if (|sdc_rd || |sdc_wr) begin
            we = !(|sdc_rd); u = (we ? sdc_wr[6:4] : sdc_rd[6:4]) == 1 ? 0 : (we ? sdc_wr[6:4] : sdc_rd[6:4]) == 2 ? 1 : 2;
            lba = sdc_sector; sdc_busy <= 1; w = 0; n = 0; st = 1;
            if (lba >= SECS) begin bad = bad + 1; $display("sector %0d of disk %0d is outside", lba, u); lba = 0; end
        end
        1: begin w = w + 1; if (w == 4) begin w = 0; st = we ? 3 : 2; end end
        2: begin
            w = w + 1;
            if (w > 40 && !(n % 16 == 0 && w % 3 != 0)) begin
                sdc_byte_in_strobe <= 1; sdc_byte_addr <= n; sdc_byte_in_data <= disk[u][lba * 512 + n];
                n = n + 1; if (n == 512) begin st = 9; nr = nr + 1; end
            end
        end
        3: begin sdc_byte_addr <= n; w = 0; st = 4; end
        4: begin w = w + 1; if (w == 4) begin disk[u][lba * 512 + n] = sdc_byte_out_data; n = n + 1; w = 0; if (n == 512) begin st = 8; nw = nw + 1; end else st = 3; end end
        8: begin w = w + 1; if (w == 60) st = 9; end
        9: begin sdc_done <= 1; sdc_busy <= 0; st = 0; end
        endcase
    end

    // ---- the 68000's bus: 16 bit cycles; a register is the high byte
    task tick(input integer c); integer q; begin q = 0; while (q < c) begin @(posedge clk_sys); if (ce28) q = q + 1; end #1; end endtask
    reg [15:0] q16;
    task rd16(input integer a); begin addr = a >> 1; rd = 1; tick(7); q16 = dout; if (nrdy) begin bad = bad + 1; $display("nrdy at a read of %06x", a); end rd = 0; tick(5); end endtask
    task wr16(input integer a, input [15:0] v); begin addr = a >> 1; din = v; tick(1); wr = 1; tick(6); wr = 0; tick(5); end endtask
    task wrb(input integer base, input integer r, input [7:0] v); wr16(base + 4 * r, {v, v}); endtask
    reg [7:0] stat;
    task fail(input string s); begin bad = bad + 1; if (bad < 20) $display("FAIL %s, status %02x", s, stat); end endtask
    // wait until (status & mask) == value; an error bit or 300000 ticks end it
    task until_st(input integer base, input [7:0] mask, input [7:0] val, output reg ok);
        integer q;
        begin
            ok = 0; q = 0; repeat (4) rd16(base + 28);
            while (!ok && q < 25000) begin rd16(base + 28); stat = q16[15:8]; q = q + 1; if ((stat & (mask | 8'h80)) == val) ok = 1; else if (!stat[7] && stat[0]) q = 25000; end
        end
    endtask
    integer cyls [0:2], hds [0:2], scs [0:2];
    function [7:0] pat(input integer un, input integer l, input integer i, input integer gen); pat = l * 29 + i * 3 + un * 101 + gen * 57 + (l >> 8) + (i >> 8) * 11; endfunction
    task task_file(input integer un, input [7:0] cmd, input integer l, input integer cnt);   // write_taskfile_chs
        integer b, t; reg ok;
        begin
            b = un == 2 ? 24'hDA1000 : 24'hDA0000; t = l / scs[un];
            wrb(b, 6, 8'hA0 | (un == 1 ? 8'h10 : 0));
            until_st(b, 8'h00, 8'h00, ok); if (!ok) fail("busy before a command");      // ata_wait_ready: after the IDENTIFY of an absent slave the status is 01
            wrb(b, 2, cnt); wrb(b, 3, l % scs[un] + 1); wrb(b, 4, t / hds[un]); wrb(b, 5, (t / hds[un]) >> 8); wrb(b, 1, 0);
            wrb(b, 6, 8'hA0 | (un == 1 ? 8'h10 : 0) | (t % hds[un])); wrb(b, 7, cmd);
        end
    endtask
    task xfer(input integer un, input [7:0] cmd, input integer l, input integer cnt, input integer mult, input integer gen);
        integer b, left, blk, i, s, w0, r0, b0; reg ok, wri; reg [15:0] v;
        begin
            b = un == 2 ? 24'hDA1000 : 24'hDA0000; wri = cmd == 8'h30 || cmd == 8'hC5; w0 = nw; r0 = nr; b0 = bad; checks = checks + 1;
            task_file(un, cmd, l, cnt);
            left = cnt; s = l; ok = 1;
            while (left > 0 && ok) begin
                until_st(b, 8'h09, 8'h08, ok);
                if (!ok) fail("no DRQ");
                else begin
                    blk = left < mult ? left : mult; left = left - blk;
                    while (blk > 0) begin
                        for (i = 0; i < 512; i = i + 2) begin
                            if (wri) begin
                                wr16(b, {pat(un, s, i, gen), pat(un, s, i + 1, gen)});
                                want[un][s * 512 + i] = pat(un, s, i, gen); want[un][s * 512 + i + 1] = pat(un, s, i + 1, gen);
                            end else begin
                                rd16(b); v = {want[un][s * 512 + i], want[un][s * 512 + i + 1]};
                                if (q16 !== v) begin bad = bad + 1; if (bad < 20) $display("FAIL read: disk %0d sector %0d byte %0d: %04x want %04x", un, s, i, q16, v); end
                            end
                        end
                        s = s + 1; blk = blk - 1;
                    end
                end
            end
            until_st(b, 8'h09, 8'h00, ok); if (!ok) fail("the command does not end");
            if (nw - w0 != (wri ? cnt : 0) || nr - r0 != (wri ? 0 : cnt)) begin bad = bad + 1; $display("FAIL command %02x of %0d sectors: %0d sectors read, %0d written", cmd, cnt, nr - r0, nw - w0); end
            $display("%s command %02x disk %0d sector %0d count %0d", bad == b0 ? "ok  " : "FAIL", cmd, un, l, cnt);
        end
    endtask
    reg [15:0] id [0:255];
    task identify(input integer un, input reg there);
        integer b, i; reg ok;
        begin
            b = un >= 2 ? 24'hDA1000 : 24'hDA0000; checks = checks + 1;
            wrb(b, 6, un[0] ? 8'hF0 : 8'hE0); wrb(b, 2, 0); wrb(b, 3, 0); wrb(b, 4, 0); wrb(b, 5, 0); wrb(b, 1, 0); wrb(b, 6, un[0] ? 8'hF0 : 8'hE0); wrb(b, 7, 8'hEC);
            until_st(b, 8'h09, 8'h08, ok);
            if (ok != there) fail(there ? "IDENTIFY: no answer" : "IDENTIFY of a drive that is not there was answered");
            if (ok) begin
                for (i = 0; i < 256; i = i + 1) begin rd16(b); id[i] = {q16[7:0], q16[15:8]}; end
                if (id[1] != cyls[un] || id[3] != hds[un] || id[6] != scs[un] || id[47][7:0] != 32 || id[49][9]) fail("IDENTIFY: geometry");
                until_st(b, 8'h08, 8'h00, ok); if (!ok) fail("IDENTIFY does not end");
            end else if (!there) begin rd16(b + 4); if (!q16[10]) fail("no abort in the error register"); end
            $display("identify unit %0d: %0d", un, ok);
        end
    endtask
    task set_multiple(input integer un, input integer m); reg ok; begin task_file(un, 8'hC6, 0, m); until_st(un == 2 ? 24'hDA1000 : 24'hDA0000, 8'h01, 8'h00, ok); if (!ok) fail("SET MULTIPLE"); end endtask

    integer i, k, un, cnts [0:5];
    initial begin
        cyls[0] = 32; hds[0] = 4; scs[0] = 16; cyls[1] = 1; hds[1] = 1; scs[1] = 1; cyls[2] = 16; hds[2] = 2; scs[2] = 32;
        for (k = 0; k < 4; k = k + 1) for (i = 0; i < SECS * 512; i = i + 1) disk[k][i] = pat(k, i / 512, i % 512, 0);
        for (k = 0; k < 3; k = k + 2) begin
            {disk[k][0], disk[k][1], disk[k][2], disk[k][3]} = "RDSK";
            {disk[k][64], disk[k][65], disk[k][66], disk[k][67]} = cyls[k]; {disk[k][68], disk[k][69], disk[k][70], disk[k][71]} = scs[k]; {disk[k][72], disk[k][73], disk[k][74], disk[k][75]} = hds[k];
        end
        for (k = 0; k < 4; k = k + 1) for (i = 0; i < SECS * 512; i = i + 1) want[k][i] = disk[k][i];
        tick(20); por = 0; tick(20); reset = 0; g_reset = 0; tick(50);
        for (i = 0; i < 8; i = i + 1) begin rd16(24'hDA0000 + 4 * i); if (q16 !== 16'hFFFF) fail("an empty port is not $FF"); end
        @(negedge clk_sys); while (!ce28) @(negedge clk_sys); sdc_img_mounted = 8'h10; sdc_img_size = SECS * 512; @(posedge clk_sys); #1 sdc_img_mounted = 0;
        tick(3);
        @(negedge clk_sys); while (!ce28) @(negedge clk_sys); sdc_img_mounted = 8'h40; sdc_img_size = 1024 * 512; @(posedge clk_sys); #1 sdc_img_mounted = 0;
        tick(6000);
        nr = 0;
        identify(0, 1); identify(1, 0); identify(2, 1); identify(3, 0);
        set_multiple(0, 32); set_multiple(2, 32);
        cnts[0] = 1; cnts[1] = 2; cnts[2] = 31; cnts[3] = 32; cnts[4] = 33; cnts[5] = 128;
        for (un = 0; un < 3; un = un + 2) for (i = 0; i < 6; i = i + 1) begin
            xfer(un, 8'hC4, 45 + i, cnts[i], 32, 0);
            xfer(un, 8'hC5, 200 + 130 * i, cnts[i], 32, i + 1);
            xfer(2 - un, 8'hC4, 3 * i, 2, 32, 0);
            xfer(un, 8'hC4, 199 + 130 * i, cnts[i] < 127 ? cnts[i] + 2 : 128, 32, 0);
        end
        for (un = 0; un < 3; un = un + 2) for (i = 0; i < 6; i = i + 1) if (cnts[i] != 128 && cnts[i] != 31) begin   // one sector a block (without SET MULTIPLE)
            xfer(un, 8'h20, 13 + i, cnts[i], 1, 0);
            xfer(un, 8'h30, 100 + i, cnts[i], 1, 9);
            xfer(un, 8'h20, 99 + i, cnts[i], 1, 0);
        end
        for (un = 0; un < 3; un = un + 2) begin   // the count register 0: 256 sectors
            xfer(un, 8'hC4, 40, 256, 32, 0); xfer(un, 8'hC5, 300, 256, 32, 7); xfer(un, 8'hC4, 299, 256, 32, 0);
            xfer(un, 8'h20, 50, 256, 1, 0); xfer(un, 8'h30, 600, 256, 1, 8); xfer(un, 8'h20, 601, 256, 1, 0);
        end
        for (k = 0; k < 4; k = k + 1) for (i = 0; i < SECS * 512; i = i + 1) if (disk[k][i] !== want[k][i]) begin
            bad = bad + 1; if (bad < 30) $display("FAIL disk %0d sector %0d byte %0d is %02x, want %02x", k, i / 512, i % 512, disk[k][i], want[k][i]); end
        if (bad == 0) $display("PASS tb_ide: %0d commands, %0d sectors read, %0d written", checks, nr, nw); else $display("FAIL tb_ide: %0d", bad);
        $finish;
    end
    initial begin #4000000000.0; $display("FAIL tb_ide: timeout"); $finish; end
endmodule
