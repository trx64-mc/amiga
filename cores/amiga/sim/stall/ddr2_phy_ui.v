// The stall bench (tb_stall.sv): what stands under the real ddr2_lean (host/ddr2_lean.v, its modules ddr2_lean and ddr2_rdlane; run.sh leaves ddr2_phy and the
// SERDES out) so that Verilator can run whole Amiga frames: the DRAM and the pads at ui_clk granularity. Queue, bank times, turn-around, refresh and the
// read pipeline are the real controller's. The clock primitives are the least ddr2_lean needs.
// A read whose command value stands in cycle m has beats 0-3 on rd_dq in cycle m + 5 and beats 4-7 in m + 6: the lane delay 3, which gives the 11 ui_clk
// from "taken by the arbiter" to data that run_lat.sh measures with the calibrated controller and the DRAM model of models/ddr2_model.v.
`timescale 1ps/1ps
module PLLE2_BASE #(
    parameter BANDWIDTH = "OPTIMIZED", STARTUP_WAIT = "FALSE", parameter real REF_JITTER1 = 0.01, CLKIN1_PERIOD = 5.0,
    parameter integer DIVCLK_DIVIDE = 1, CLKFBOUT_MULT = 6, CLKOUT0_DIVIDE = 1, CLKOUT1_DIVIDE = 1,
    parameter real CLKFBOUT_PHASE = 0.0, CLKOUT0_PHASE = 0.0, CLKOUT0_DUTY_CYCLE = 0.5, CLKOUT1_PHASE = 0.0, CLKOUT1_DUTY_CYCLE = 0.5
) (input wire CLKIN1, CLKFBIN, PWRDWN, RST, output wire CLKFBOUT, CLKOUT0, output reg CLKOUT1, output wire CLKOUT2, CLKOUT3, CLKOUT4, CLKOUT5, LOCKED);
    assign {CLKFBOUT, CLKOUT0, CLKOUT2, CLKOUT3, CLKOUT4, CLKOUT5} = 6'd0;
    assign LOCKED = 1'b1;
    initial CLKOUT1 = 1'b0;
    always #6668 CLKOUT1 = ~CLKOUT1;                 // 75 MHz
endmodule
module BUFG (input wire I, output wire O); assign O = I; endmodule
module IDELAYCTRL (input wire REFCLK, RST, output wire RDY); assign RDY = 1'b1; endmodule

module ddr2_phy (
    input  wire        clk300, ui_clk, rst, ck_en, cke, odt,
    input  wire [12:0] c0_a, c1_a,
    input  wire [2:0]  c0_ba, c1_ba,
    input  wire        c0_ras_n, c0_cas_n, c0_we_n, c1_ras_n, c1_cas_n, c1_we_n,
    input  wire [63:0] wd,
    input  wire [7:0]  wm,
    input  wire        wr_act, wr_oe,
    input  wire [4:0]  tap0, tap1,
    input  wire        tap_ld,
    input  wire [1:0]  slip,
    output wire [31:0] rd_dq0, rd_dq1,
    output wire [7:0]  rd_dqs0, rd_dqs1,
    inout  wire [15:0] ddr2_dq,
    inout  wire [1:0]  ddr2_dqs_p, ddr2_dqs_n,
    output wire [12:0] ddr2_addr,
    output wire [2:0]  ddr2_ba,
    output wire        ddr2_ras_n, ddr2_cas_n, ddr2_we_n,
    output wire [0:0]  ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n,
    output wire [1:0]  ddr2_dm,
    output wire [0:0]  ddr2_odt
);
    reg [127:0] mem [0:(1 << 23) - 1];               // by the controller's address: {row, column, bank} = app_addr[25:3]
    wire        acc = ~c0_ras_n & c0_cas_n & ~c1_cas_n;
    wire [22:0] a = {c0_a, c1_a[9:3], c0_ba};
    reg  [127:0] rp [0:6];
    reg  [22:0] wa1, wa2, wa3;
    integer     i;
    reg  [63:0] q = 64'd0;
    always @(posedge ui_clk) begin
        rp[0] <= mem[a];
        for (i = 1; i < 7; i = i + 1) rp[i] <= rp[i-1];
        q <= rp3v ? rp[3][63:0] : rp[4][127:64];
        rv <= {rv[5:0], acc & c1_we_n};
        // the data of a write whose command stands in cycle m is on wd in m + 2 and m + 3 (ddr2_lean: wp[1], wp[2])
        wv <= {wv[2:0], acc & ~c1_we_n};
        wa1 <= a; wa2 <= wa1; wa3 <= wa2;
        for (i = 0; i < 8; i = i + 1) begin
            if (wv[1] & ~wm[i]) mem[wa2][8*i +: 8] <= wd[8*i +: 8];
            if (wv[2] & ~wm[i]) mem[wa3][64 + 8*i +: 8] <= wd[8*i +: 8];
        end
    end
    reg  [6:0]  rv = 7'd0;
    reg  [3:0]  wv = 4'd0;
    wire        rp3v = rv[3];
    // the lanes: beat b of 16 bits, lane 0 its low byte
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : l
        assign rd_dq0[8*g +: 8] = q[16*g +: 8];
        assign rd_dq1[8*g +: 8] = q[16*g + 8 +: 8];
    end endgenerate
    assign {rd_dqs0, rd_dqs1} = 16'd0;
    assign ddr2_addr = 13'd0; assign ddr2_ba = 3'd0; assign {ddr2_ras_n, ddr2_cas_n, ddr2_we_n} = 3'b111;
    assign ddr2_ck_p = 1'b0; assign ddr2_ck_n = 1'b1; assign ddr2_cke = 1'b1; assign ddr2_cs_n = 1'b0; assign ddr2_dm = 2'b00; assign ddr2_odt = 1'b0;
    assign ddr2_dq = 16'hzzzz; assign ddr2_dqs_p = 2'bzz; assign ddr2_dqs_n = 2'bzz;
endmodule
