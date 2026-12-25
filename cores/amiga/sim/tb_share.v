// T362: the shared folder's window (amiga_share.v) as the CPU's port and the application see it: the nanomig handshake (fastram_sel held until a toggle of ready), the byte order
// of the driver (the byte at an even address is the high byte), byte and word writes, a long as two words, the bell, the reply copy (never half a word), an aborted cycle,
// the application's byte reads and writes. The CPU's side runs on sys_clk (10 ns), the application's on cpu_clk (14 ns).
`timescale 1ns / 1ps
module tb_share;
    reg sys_clk = 0, cpu_clk = 0;
    always #5 sys_clk = ~sys_clk;
    always #7 cpu_clk = ~cpu_clk;
    reg c_sel = 0, c_wr = 0; reg [12:1] c_addr = 0; reg [1:0] c_be = 0; reg [15:0] c_din = 0;
    wire [15:0] c_dout; wire c_ready, c_busy;
    reg a_we = 0, a_re = 0; reg [13:0] a_a = 0; reg [7:0] a_wdata = 0; wire [7:0] a_rdata;
    amiga_share dut (.sys_clk(sys_clk), .c_sel(c_sel), .c_wr(c_wr), .c_addr(c_addr), .c_be(c_be), .c_din(c_din), .c_dout(c_dout), .c_ready(c_ready), .c_busy(c_busy),
                     .cpu_clk(cpu_clk), .a_we(a_we), .a_re(a_re), .a_a(a_a), .a_wdata(a_wdata), .a_rdata(a_rdata));
    integer fails = 0, n = 0;
    task check(input [255:0] what, input [31:0] got, input [31:0] want);
        begin n = n + 1; if (got !== want) begin fails = fails + 1; $display("FAIL %0s: got %h want %h", what, got, want); end end
    endtask
    // one CPU cycle: the address and data first, the strobes a few clocks later for a write (the 68000 raises them late), until the toggle
    reg [15:0] q;
    task cpu(input wr, input [12:1] w, input [1:0] be, input [15:0] d);
        reg r0; integer t;
        begin
            r0 = c_ready; c_wr = wr; c_addr = w; c_din = d; c_sel = 1; c_be = 0;
            repeat (wr ? 4 : 0) @(posedge sys_clk);
            c_be = be;
            t = 0;
            while (c_ready === r0 && t < 20) begin @(posedge sys_clk); t = t + 1; end
            check("cycle ends", c_ready !== r0, 1);
            q = c_dout;
            @(posedge sys_clk); c_sel = 0; c_be = 0; c_wr = 0;
            repeat (3) @(posedge sys_clk);
        end
    endtask
    reg [7:0] b;
    task app_rd(input [13:0] a);
        begin @(posedge cpu_clk); a_a = a; a_re = 1; @(posedge cpu_clk); a_re = 0; repeat (2) @(posedge cpu_clk); b = a_rdata; repeat (2) @(posedge cpu_clk); end
    endtask
    task app_wr(input [13:0] a, input [7:0] d);
        begin @(posedge cpu_clk); a_a = a; a_wdata = d; a_we = 1; @(posedge cpu_clk); a_we = 0; repeat (5) @(posedge cpu_clk); end
    endtask
    integer i, bad;
    reg r0;
    initial begin
        repeat (5) @(posedge sys_clk);
        // the bell: nothing rung
        app_rd(14'h1E0); check("bell 0", b, 0);
        // word write, bytes seen big endian by the application
        cpu(1, 12'h800, 2'b11, 16'h1234);
        app_rd(14'h2000 + 14'h1000); check("hi byte", b, 8'h12);
        app_rd(14'h2000 + 14'h1001); check("lo byte", b, 8'h34);
        app_rd(14'h1E0); check("a write elsewhere rings no bell", b, 0);
        // byte writes: upper strobe only, lower strobe only
        cpu(1, 12'h801, 2'b10, 16'hAB00); cpu(1, 12'h801, 2'b01, 16'h00CD);
        cpu(0, 12'h801, 2'b11, 0); check("two byte writes", q, 16'hABCD);
        cpu(0, 12'h801, 2'b01, 0); check("a byte read returns the word", q, 16'hABCD);
        // the application writes, the CPU reads a long as two words
        app_wr(14'h2000 + 14'h1010, 8'hDE); app_wr(14'h2000 + 14'h1011, 8'hAD); app_wr(14'h2000 + 14'h1012, 8'hBE); app_wr(14'h2000 + 14'h1013, 8'hEF);
        cpu(0, 12'h808, 2'b11, 0); check("long hi word", q, 16'hDEAD);
        cpu(0, 12'h809, 2'b11, 0); check("long lo word", q, 16'hBEEF);
        // the bell: a write of the CPU to the word at offset 0, not a read of it
        cpu(0, 12'h000, 2'b11, 0);
        app_rd(14'h1E0); check("a read rings no bell", b, 0);
        cpu(1, 12'h001, 2'b11, 16'hA55A);
        cpu(1, 12'h002, 2'b11, 16'h1111);
        app_rd(14'h1E0); check("others ring no bell", b, 0);
        cpu(1, 12'h000, 2'b11, 16'hB07C);
        repeat (6) @(posedge cpu_clk);
        app_rd(14'h1E0); check("bell rung", b, 1);
        app_wr(14'h1E1, 8'h00);
        app_rd(14'h1E0); check("bell acknowledged", b, 0);
        // the request words are as the Amiga wrote them: bytes 0,1 = B0 7C; the answer is written first, the reply last
        app_rd(14'h2000); check("req hi", b, 8'hB0);
        app_rd(14'h2001); check("req lo", b, 8'h7C);
        app_wr(14'h2000 + 14'h4, 8'h00); app_wr(14'h2000 + 14'h5, 8'h00); app_wr(14'h2000 + 14'h6, 8'h00); app_wr(14'h2000 + 14'h7, 8'h01);
        // the CPU polls the word at offset 2 while the reply is written: only the old or the new word, never a mix
        bad = 0; r0 = 0;
        fork
            begin for (i = 0; i < 40; i = i + 1) begin cpu(0, 12'h001, 2'b11, 0); if (q !== 16'hA55A && q !== 16'hB07C) bad = bad + 1; if (q === 16'hB07C) r0 = 1; end end
            begin repeat (60) @(posedge cpu_clk); app_wr(14'h1E2, 8'h00); end
        join
        check("no half reply", bad, 0); check("the reply arrived", r0, 1);
        cpu(0, 12'h002, 2'b11, 0); check("the answer words are the application's", q, 16'h0000);
        cpu(0, 12'h003, 2'b11, 0); check("the answer words are the application's (2)", q, 16'h0001);
        app_rd(14'h1E0); check("a reply rings no bell", b, 0);
        app_rd(14'h2002); check("copy hi", b, 8'hB0);
        app_rd(14'h2003); check("copy lo", b, 8'h7C);
        // a cycle that is dropped before its strobes (a reset) ends with no toggle
        r0 = c_ready; c_sel = 1; c_wr = 1; c_addr = 12'h900; c_be = 0; repeat (10) @(posedge sys_clk); c_sel = 0; repeat (6) @(posedge sys_clk);
        check("no toggle after an aborted cycle", c_ready === r0, 1);
        // the last word of the window and the first of the next page
        cpu(1, 12'hFFF, 2'b11, 16'h5A5A); cpu(0, 12'hFFF, 2'b11, 0); check("last word", q, 16'h5A5A);
        app_rd(14'h3FFE); check("last word, app hi", b, 8'h5A);
        if (fails == 0) $display("PASS tb_share (%0d checks)", n); else $display("FAIL tb_share: %0d of %0d", fails, n);
        $finish;
    end
    initial begin #2000000; $display("FAIL tb_share: timeout"); $finish; end
endmodule
