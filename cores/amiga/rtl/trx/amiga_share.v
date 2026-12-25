// T362: the shared folder's window. MiSTer's Amiga file system driver (MiSTerFileSystem, installed on the Amiga, `mount share:`) talks through 8 KB
// at $DD4000-$DD5FFF: the request flag (a word at +0, a word at +2), the request and its answer at +4, the data at +$1000. The driver busy-waits for the
// word at +2 to equal the one it wrote at +0. This module is that RAM: two block RAMs (one per byte lane, 4096 x 8) that the CPU reaches as a RAM of
// 16-bit words at its place in the memory map, and the application as bytes in the core's register window (pages 2 and 3, 0x2000-0x3FFF).
//   CPU side (sys_clk)  the toggle handshake of the fast RAM port (the nanomig wrapper: fastram_sel while the cycle is open, a toggle of `ready`
//                       ends it). The access begins when a byte strobe is up (a write's strobes come after its address) and takes three clocks. The
//                       byte order is the CPU's: the byte at an even address is the high byte of the word. No cache sits in front of it: the
//                       chipset's DDR2 line cache (amiga_mem) is not on this path at all, and neither core has a CPU cache (ENABLE_CACHE is off).
//   application side    byte reads and writes at 0x2000 + offset (cpu_clk); a read answers one clock after the request, as the pixel layer's.
//   the request flag    a write of the CPU to the word at offset 0 rings the bell: SHARE_STATUS (0x1E0) b0 reads 1 until SHARE_ACK (0x1E1) is written.
//   the answer          SHARE_REPLY (0x1E2) copies the word at offset 0 to the word at offset 2 in one write of the RAM: the driver's wait ends on a
//                       complete word, never on half of it. The application writes the answer bytes first, the reply last.
// Written for this project (the driver's protocol is MiSTer's: Minimig-AGA_MiSTer extra/MiSTerFileSystem.c, support/minimig/minimig_share.cpp).
`timescale 1ns / 1ps
module amiga_share (
    // the CPU (sys_clk)
    input  wire        sys_clk,
    input  wire        c_sel,                     // a CPU cycle in the window is open (held until `c_ready` flips)
    input  wire        c_wr,
    input  wire [12:1] c_addr,                    // the word of the window
    input  wire [1:0]  c_be,                      // {high byte, low byte}, active high
    input  wire [15:0] c_din,
    output reg  [15:0] c_dout = 16'd0,
    output reg         c_ready = 1'b0,            // toggles when the access is done; c_dout is valid then
    output wire        c_busy,
    // the application (cpu_clk): amiga_regs forwards pages 2-3 and the registers 0x1E0-0x1E3
    input  wire        cpu_clk,
    input  wire        a_we,
    input  wire        a_re,
    input  wire [13:0] a_a,                       // [13] 1 = the window (byte [12:0]), 0 = a register ([1:0])
    input  wire [7:0]  a_wdata,
    output wire [7:0]  a_rdata
);
    // ------------------------------------------------------------------ the RAM, a lane per byte
    (* ram_style = "block" *) reg [7:0] mem_h [0:4095];
    (* ram_style = "block" *) reg [7:0] mem_l [0:4095];
    integer i;
    initial for (i = 0; i < 4096; i = i + 1) begin mem_h[i] = 8'd0; mem_l[i] = 8'd0; end

    // port A: the CPU
    reg  [1:0]  ph = 2'd0;                        // 0 idle / waiting for a strobe, 1 the RAM is addressed, 2 its output is valid, 3 done
    reg         act = 1'b0;
    reg  [7:0]  qa_h = 8'd0, qa_l = 8'd0;
    wire        a_go = ph == 2'd1 && c_sel;
    wire        wa_h = a_go & c_wr & c_be[1];
    wire        wa_l = a_go & c_wr & c_be[0];
    always @(posedge sys_clk) begin
        if (wa_h) mem_h[c_addr] <= c_din[15:8];
        qa_h <= mem_h[c_addr];
    end
    always @(posedge sys_clk) begin
        if (wa_l) mem_l[c_addr] <= c_din[7:0];
        qa_l <= mem_l[c_addr];
    end
    reg rq = 1'b0;                                // toggles at a write to the word at offset 0
    always @(posedge sys_clk) begin
        if (!c_sel) ph <= 2'd0;
        else case (ph)
        2'd0: if (|c_be) ph <= 2'd1;
        2'd1: begin
            ph <= 2'd2;
            if (c_wr && c_addr == 12'd0 && |c_be) rq <= ~rq;
        end
        2'd2: begin
            c_dout <= {qa_h, qa_l};
            c_ready <= ~c_ready;
            ph <= 2'd3;
        end
        default: ;
        endcase
    end
    assign c_busy = ph == 2'd1 || ph == 2'd2;      // an access under way (three clocks): the Freeze waits for it, not for a cycle the held CPU has not finished

    // ------------------------------------------------------------------ port B: the application
    (* ASYNC_REG = "TRUE" *) reg [1:0] rq_s = 2'b00;
    always @(posedge cpu_clk) rq_s <= {rq_s[0], rq};
    reg ack_t = 1'b0;                             // the value of the bell that the application has seen
    reg [1:0] rep = 2'd0;                         // the reply copy: 1 word 0 is read, 2 it is written to word 1
    wire b_win = a_a[13];
    wire b_ctl = ~a_a[13];
    wire w_ack = a_we & b_ctl & a_a[1:0] == 2'd1;
    wire w_rep = a_we & b_ctl & a_a[1:0] == 2'd2;
    wire [11:0] b_addr = rep == 2'd2 ? 12'd1 : (rep == 2'd1 ? 12'd0 : a_a[12:1]);
    wire        b_rd = a_re & b_win;
    wire        wb_h = rep == 2'd2 | (a_we & b_win & ~a_a[0] & rep == 2'd0);
    wire        wb_l = rep == 2'd2 | (a_we & b_win &  a_a[0] & rep == 2'd0);
    reg  [7:0]  qb_h = 8'd0, qb_l = 8'd0;
    wire [7:0]  wd_h = rep == 2'd2 ? qb_h : a_wdata;
    wire [7:0]  wd_l = rep == 2'd2 ? qb_l : a_wdata;
    always @(posedge cpu_clk) begin
        if (wb_h | b_rd | rep == 2'd1) begin      // one enable for the port, the form of a true dual port block RAM (read first)
            if (wb_h) mem_h[b_addr] <= wd_h;
            qb_h <= mem_h[b_addr];
        end
    end
    always @(posedge cpu_clk) begin
        if (wb_l | b_rd | rep == 2'd1) begin      // one enable for the port, the form of a true dual port block RAM (read first)
            if (wb_l) mem_l[b_addr] <= wd_l;
            qb_l <= mem_l[b_addr];
        end
    end
    reg lane = 1'b0;
    reg c_q = 1'b0;
    reg [7:0] ctl_q = 8'd0;
    always @(posedge cpu_clk) begin
        if (w_ack) ack_t <= rq_s[1];
        case (rep)
        2'd0: if (w_rep) rep <= 2'd1;
        2'd1: rep <= 2'd2;
        default: rep <= 2'd0;
        endcase
        if (a_re) begin
            lane <= a_a[0];
            c_q <= b_ctl;
            ctl_q <= {7'd0, rq_s[1] != ack_t};
        end
    end
    assign a_rdata = c_q ? ctl_q : (lane ? qb_l : qb_h);
endmodule
