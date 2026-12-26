// T370: the decoder of the hard disk driver's ROM: gary.v and minimig_sram_bridge.v as minimig.v connects them. $F00000-$F0FFFF read by the CPU goes to +0x800000 of the memory and to nothing else;
// a write, another address or a cycle of Agnus does not.
`timescale 1ns/1ps
module tb_hdrom;
    reg clk = 0; always #5 clk = ~clk;
    reg [23:1] a = 0; reg rd = 0, hwr = 0, lwr = 0, dbr = 0, ovl = 0;
    wire [23:1] ra; wire [3:0] sel_chip; wire [2:0] sel_slow; wire sel_kick, sel_k256, sel_hdrom, ram_rd, ram_hwr, ram_lwr, sel_reg, sel_ide, sel_gayle;
    gary g (.ce28(1'b1), .clk(clk), .reset(1'b0), .cpu_address_in(a), .dma_address_in(20'h12345), .ram_address_out(ra), .cpu_data_out(16'h0), .custom_data_out(16'h0), .ram_data_out(16'h0),
        .a1k(1'b0), .bootrom(1'b0), .cpu_rd(rd), .cpu_hwr(hwr), .cpu_lwr(lwr), .cpu_hlt(1'b0), .ovl(ovl), .dbr(dbr), .dbwe(1'b0), .memory_config(4'b1111), .hdc_ena(1'b1), .ecs(1'b0), .rtc_en(1'b0),
        .ram_rd(ram_rd), .ram_hwr(ram_hwr), .ram_lwr(ram_lwr), .sel_chip(sel_chip), .sel_slow(sel_slow), .sel_kick(sel_kick), .sel_kick256kmirror(sel_k256), .sel_hdrom(sel_hdrom),
        .sel_reg(sel_reg), .sel_ide(sel_ide), .sel_gayle(sel_gayle));
    wire bhe, ble, we, oe; wire [23:1] ma;
    minimig_sram_bridge b (.clk(clk), .c1(1'b0), .c3(1'b0), .bank(8'h00), .address_in(ra), .data_in(16'h0), .rd(ram_rd), .hwr(ram_hwr), .lwr(ram_lwr), ._bhe(bhe), ._ble(ble), ._we(we), ._oe(oe),
        .hdrom(sel_hdrom), .address(ma), .ramdata_in(16'h0));
    integer bank, k, d, o, bad = 0, n = 0; reg want;
    initial begin
        for (o = 0; o < 2; o = o + 1) for (d = 0; d < 2; d = d + 1) for (bank = 0; bank < 256; bank = bank + 1) for (k = 0; k < 6; k = k + 1) begin
            ovl = o; dbr = d;
            a = {bank[7:0], k[0] ? 15'h7FFF : 15'h2A5A};
            rd = k[2:1] == 0; hwr = k[2:1] == 1; lwr = k[2:1] == 2;
            #1;
            want = bank == 8'hF0 && rd && !dbr; n = n + 1;
            if (sel_hdrom !== want) begin bad = bad + 1; if (bad < 10) $display("bank %02x rd %b dbr %b ovl %b: sel_hdrom %b", bank[7:0], rd, dbr, ovl, sel_hdrom); end
            if (want && (ma !== {8'h80, a[15:1]} || oe !== 0 || we !== 1 || |sel_chip || |sel_slow || sel_kick || sel_reg || sel_ide || sel_gayle)) begin
                bad = bad + 1; if (bad < 10) $display("$F0 read: memory %06x oe %b we %b, other selects %b", {ma, 1'b0}, oe, we, {sel_chip, sel_slow, sel_kick, sel_reg, sel_ide, sel_gayle}); end
            if (!want && (oe !== 1 || we !== 1)) begin bad = bad + 1; if (bad < 10) $display("bank %02x: a memory cycle without a bank", bank[7:0]); end
        end
        if (bad == 0 && n == 6144) $display("PASS tb_hdrom (%0d cycles)", n); else $display("FAIL tb_hdrom %0d of %0d", bad, n);
        $finish;
    end
endmodule
