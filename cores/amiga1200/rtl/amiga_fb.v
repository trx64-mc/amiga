// The Amiga's picture into the frame buffers in the DDR2 (T364). The same file in both cores (cores/amiga/rtl/trx, cores/amiga1200/rtl; tests/tools/test_same_files.py compares them).
// Written for this project.
//
// The contract: a buffer that is reported done is complete. All 540 rows of 720 pixels are defined, and every line in it is of the frame (or of the pair of fields) that was reported.
// The readers of a buffer (the pixel layer, the A/V port, the still of the application) take that for granted.
//
//   amiga_fb_cap  sys_clk  the window, the pixels and the sprite bits into the line buffer; one command for a line, one for the end of a frame
//   (queue)                eight commands, in order
//   amiga_fb_eng  ui_clk   carries them out: a line to one row or to two, the motion fix, at the end of a frame the black around the picture
//   amiga_fb_shape         what lies in each buffer: which rows and columns are not black
//
// Commands (CW bits): {end, buffer[1:0], a[9:0], b[9:0], cols[6:0], f[2:0]}; a "unit" is 8 hires pixels
//   line  a = row, b[6:0] = units the source filled (the rest up to cols is black), f = {to two rows, motion fix, first line of the field}
//   end   a = first row of the picture, b = the row after its last one, f = {both parities of rows, the parity, report the buffer}
// The end carries the picture's shape; the engine blackens what the buffer still holds outside it, then reports. Nothing in the capture waits for that, and nothing cancels a command.
//
// Room: at most 3 lines (4 slots of the line buffer, one of them being filled) and 3 ends are under way, so the 8 commands cannot overflow and need no "full".
//
// A frame starts only with a buffer of its own: the one it still has, or a free one (free: not shown, not committed, not the newest complete one, not being written: amiga_regs). Without one,
// or with 3 ends under way, the whole frame is dropped and counted. The writer keeps a buffer until it reports it; a frame that was cut short by a reset or lost a line is written again.
// A line that finds 3 lines waiting is lost and counted, and its frame is not reported: a frame less is a repeated picture for 20 ms, a stale line is an error in the picture. After three
// frames in a row that lost a line the fourth is reported as it is: under an overload that lasts, a stale line is better than a picture that stands still.
//
// Rows: without interlace a line goes to rows 2k and 2k + 1; in a doubled mode (dbl) line k goes to row top + k; in a woven interlaced screen line k of the field f goes to row 2k + f, and
// the two fields of a pair share the buffer, reported after the second. A field with the parity of the one before it (a program that holds LOF) has no partner: it is written like a frame.
// The motion fix: where this line, the line before it in the field or the first field's row above shows a sprite pixel, that row gets the mean of the two lines of the second field.
`timescale 1ns / 1ps
module amiga_fb #(
    parameter integer    PX32 = 0,                  // 0: RGB565, 8 pixels to a 128-bit word; 1: {8'h00, R, G, B}, 4 pixels to a word
    parameter     [26:0] FB_BASE_W = 27'h0E80000,   // buffer 0, address in 16-bit words, a multiple of the distance
    parameter integer    BUF_LOG2 = 19              // the distance of the buffers: 2^BUF_LOG2 16-bit words (19 for RGB565, 20 for 32 bits: one buffer fits)
) (
    input  wire         sys_clk,
    input  wire         sys_rst,
    input  wire         ce28,
    input  wire [7:0]   r,                          // a core with 4 bits a channel gives them twice
    input  wire [7:0]   g,
    input  wire [7:0]   b,
    input  wire         spr,                        // Denise shows a sprite pixel here
    input  wire         hblank,
    input  wire         vblank,
    input  wire         lace,
    input  wire         field1,
    input  wire         weave,                      // 0: every field alone, as without interlace
    input  wire         mfix,                       // the motion fix in a woven screen
    input  wire         dbl,                        // a doubled mode: a pixel is one tick, a line one row; its place as amiga_dbl.v gives it
    input  wire [9:0]   dbl_x,
    input  wire [9:0]   dbl_y,
    input  wire [9:0]   dbl_top,
    input  wire [34:0]  win,                        // the crop window {in a doubled mode too, lines[9:0], cols[6:0], skip_y[7:0], skip_x[8:0]}, taken as a whole where a frame starts
    input  wire         enable,
    output wire         quiet,                      // nothing is on its way to the DDR2
    input  wire [2:0]   free,                       // the buffers a frame may take; each bit crosses on its own
    output wire         frame_start_tgl,            // the writer took the buffer start_buf
    output wire [1:0]   start_buf,
    output wire         frame_done_tgl,             // the buffer done_buf is complete
    output wire [1:0]   done_buf,
    output wire         field_tgl,                  // a frame or a field has ended (the machine's rate, also while frames are dropped)
    output wire [15:0]  frames,
    output wire [15:0]  losses,                     // {frames dropped, lines lost}
    input  wire         ui_clk,
    input  wire         ui_rst,
    output wire         a_valid,
    output wire [26:0]  a_addr,
    output wire [127:0] a_data,
    output wire [15:0]  a_mask,                     // 1 = byte not written
    input  wire         a_ready                     // the word is taken in this clock
);
    localparam integer LW = PX32 ? 96 : 128;        // the line buffer's word: a DDR2 word without the zero bytes
    localparam integer LA = PX32 ? 10 : 9;
    localparam integer CW = 33;

    // ---- the line buffer and the pixels to correct, 4 slots
    wire            lw, mw;
    wire [LA-1:0]   lwa, lra;
    wire [LW-1:0]   lwd;
    wire [8:0]      mwa, mra;
    wire [7:0]      mwd;
    wire            rd_en, rd_blk;
    reg  [LW-1:0]   lb [0:(1 << LA) - 1];
    reg  [7:0]      mk [0:511];
    reg  [LW-1:0]   lb_q;
    reg  [7:0]      mk_q;
    always @(posedge sys_clk) if (lw) lb[lwa] <= lwd;
    always @(posedge ui_clk) if (rd_en) begin if (rd_blk) lb_q <= {LW{1'b0}}; else lb_q <= lb[lra]; end      // a black word: the block RAM's output is reset, no multiplexer behind it
    always @(posedge sys_clk) if (mw) mk[mwa] <= mwd;
    always @(posedge ui_clk) if (rd_en) mk_q <= mk[mra];

    // ---- the queue: the entry is written a clock before the pointer that shows it moves, and stays until its command is done
    wire            c_put, c_pop;
    wire [CW-1:0]   c_in;
    (* ram_style = "distributed" *) reg [CW-1:0] q [0:7];
    reg  [3:0]      wp = 4'd0, wg = 4'd0;
    reg  [3:0]      rp = 4'd0;
    (* ASYNC_REG = "TRUE" *) reg [3:0] wg_1 = 4'd0, wg_2 = 4'd0;
    always @(posedge sys_clk) begin
        if (c_put) begin q[wp[2:0]] <= c_in; wp <= wp + 4'd1; end
        wg <= wp ^ (wp >> 1);
    end
    always @(posedge ui_clk) begin
        wg_1 <= wg; wg_2 <= wg_1;
        if (c_pop) rp <= rp + 4'd1;
    end
    wire            c_have = wg_2 != (rp ^ (rp >> 1));
    wire [CW-1:0]   c_out = q[rp[2:0]];

    // ---- back: a toggle for each command done; an end's report stands from its toggle to the next one
    wire            ln_tgl, en_tgl, en_rep;
    wire [1:0]      en_buf;
    (* ASYNC_REG = "TRUE" *) reg [2:0] ln_s = 3'd0, en_s = 3'd0;
    always @(posedge sys_clk) begin ln_s <= {ln_s[1:0], ln_tgl}; en_s <= {en_s[1:0], en_tgl}; end

    amiga_fb_cap #(.PX32(PX32), .LW(LW), .LA(LA), .CW(CW)) cap (
        .clk(sys_clk), .rst(sys_rst), .ce28(ce28), .r(r), .g(g), .b(b), .spr(spr), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
        .weave(weave), .mfix(mfix), .dbl(dbl), .dbl_x(dbl_x), .dbl_y(dbl_y), .dbl_top(dbl_top), .win(win), .enable(enable), .free(free), .quiet(quiet),
        .lw(lw), .lwa(lwa), .lwd(lwd), .mw(mw), .mwa(mwa), .mwd(mwd), .c_put(c_put), .c_in(c_in),
        .ln_ev(ln_s[2] ^ ln_s[1]), .en_ev(en_s[2] ^ en_s[1]), .en_rep(en_rep), .en_buf(en_buf),
        .frame_start_tgl(frame_start_tgl), .start_buf(start_buf), .frame_done_tgl(frame_done_tgl), .done_buf(done_buf), .field_tgl(field_tgl),
        .frames(frames), .losses(losses));

    amiga_fb_eng #(.PX32(PX32), .LW(LW), .LA(LA), .CW(CW), .FB_BASE_W(FB_BASE_W), .BUF_LOG2(BUF_LOG2)) eng (
        .clk(ui_clk), .rst(ui_rst), .c_have(c_have), .c(c_out), .c_pop(c_pop), .ln_tgl(ln_tgl), .en_tgl(en_tgl), .en_rep(en_rep), .en_buf(en_buf),
        .rd_en(rd_en), .rd_blk(rd_blk), .lra(lra), .lb_q(lb_q), .mra(mra), .mk_q(mk_q),
        .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_mask(a_mask), .a_ready(a_ready));
endmodule

// The capture side (sys_clk; the pixel path moves on ce28, the end of a line and of a frame on every clock: they finish while the machine is held).
module amiga_fb_cap #(
    parameter integer PX32 = 0, LW = 128, LA = 9, CW = 33
) (
    input  wire          clk, rst, ce28,
    input  wire [7:0]    r, g, b,
    input  wire          spr, hblank, vblank, lace, field1, weave, mfix, dbl,
    input  wire [9:0]    dbl_x, dbl_y, dbl_top,
    input  wire [34:0]   win,
    input  wire          enable,
    input  wire [2:0]    free,
    output wire          quiet,
    output wire          lw,
    output wire [LA-1:0] lwa,
    output wire [LW-1:0] lwd,
    output wire          mw,
    output wire [8:0]    mwa,
    output wire [7:0]    mwd,
    output wire          c_put,
    output wire [CW-1:0] c_in,
    input  wire          ln_ev, en_ev, en_rep,
    input  wire [1:0]    en_buf,
    output reg           frame_start_tgl = 1'b0,
    output wire [1:0]    start_buf,
    output reg           frame_done_tgl = 1'b0,
    output reg  [1:0]    done_buf = 2'd0,
    output reg           field_tgl = 1'b0,
    output reg  [15:0]   frames = 16'd0,
    output wire [15:0]   losses
);
    localparam integer PB = PX32 ? 24 : 16;
    reg         hb_d = 1'b1, vb_d = 1'b1;
    wire        f_start = ce28 & vb_d & ~vblank;
    wire        f_end   = ce28 & ~vb_d & vblank;
    wire        l_start = ce28 & hb_d & ~hblank;
    wire        l_end   = ce28 & ~hb_d & hblank;

    // ---- the frame: what it is, taken where it starts
    reg  [1:0]  buf_i = 2'd0;                       // the buffer the writer has,
    reg         have = 1'b0;                        // from the start of a frame until its end is queued with a report. A reset does not take it back: amiga_regs counts it as busy
    reg         in_frame = 1'b0;
    reg         pair_open = 1'b0;                   // the field before was the first of a pair
    reg         p_lace = 1'b0, p_f1 = 1'b0;         // the field before: woven screen, its parity
    reg         f_wv = 1'b0, f_f1 = 1'b0, f_sec = 1'b0;     // a field of a pair, its parity, the second one
    reg         f_dbl = 1'b0, f_fix = 1'b0;
    reg  [9:0]  f_x0 = 10'd0, f_y0 = 10'd0, f_n = 10'd0, f_top = 10'd0;
    reg  [6:0]  f_cols = 7'd0;
    reg         f_load = 1'b0;
    reg         f_drop = 1'b0;
    reg         lost = 1'b0;                        // a line of this frame is not in the buffer
    reg  [1:0]  bad = 2'd0;                         // frames in a row that were not reported
    reg  [1:0]  lines = 2'd0, ends = 2'd0;          // commands under way
    reg  [7:0]  n_lost = 8'd0, n_drop = 8'd0;
    assign start_buf = buf_i;
    assign losses = {n_drop, n_lost};

    wire        lace_e = lace & weave & ~dbl;
    wire        sec_n  = pair_open & lace_e & (field1 != p_f1);
    wire        wv_n   = lace_e & ~(p_lace & (field1 == p_f1));
    wire        go     = enable & ~rst & (ends != 2'd3) & (sec_n | have | (|free));
    wire        w_on   = ~dbl | win[34];            // the crop window counts
    wire [9:0]  w_max  = dbl ? 10'd540 : 10'd270;
    wire [9:0]  w_n    = win[33:24];
    wire [6:0]  w_cols = win[23:17];

    // ---- the line
    reg         cap = 1'b0;                         // the line is in the window
    reg         l_fin = 1'b0;                       // the line has ended: its last unit is filled up, then it goes to the queue
    reg         f_fin = 1'b0;                       // the frame has ended: after its last line the end goes to the queue
    reg         phase = 1'b0;
    reg  [9:0]  x_skip = 10'd0, y_skip = 10'd0, y_left = 10'd0, row = 10'd0;
    reg         first = 1'b0;                       // the field's first line
    reg  [9:0]  bot_1 = 10'd0;                      // the row after the first field's last line: the motion fix writes no row the first field has not
    reg  [2:0]  px = 3'd0;                          // the pixel of the unit
    reg  [6:0]  un = 7'd0;                          // the unit of the line
    reg  [1:0]  slot = 2'd0;
    reg  [LW-PB-1:0] acc = {(LW-PB){1'b0}};
    reg  [6:0]  sh = 7'd0;                          // the sprite bits of the unit's pixels, the oldest in bit 0

    wire        pix  = ce28 & ~hblank & ~hb_d & (f_dbl | phase) & cap & (x_skip == 10'd0) & (un != f_cols);
    wire        pad  = l_fin & (px != 3'd0);
    wire        put  = pix | pad;
    wire        rep_px = (PX32 == 0) & ~f_dbl;      // the A500 fills the unit with the line's last pixel, the A1200 with black (the Minimig's line ends 3 pixels before the default window does)
    wire [PB-1:0] pin, pfill;
    generate if (PX32) begin : g_p
        assign pin = {r, g, b};
        assign pfill = {PB{1'b0}};
    end else begin : g_p
        assign pin = {r[7:3], g[7:2], b[7:3]};
        assign pfill = f_dbl ? {PB{1'b0}} : acc[LW-PB-1 -: PB];
    end endgenerate
    wire [LW-1:0] word = {pix ? pin : pfill, acc};
    wire [7:0]  byt  = {pix ? spr : (rep_px & sh[6]), sh};
    wire        u_end = put & (px == 3'd7);
    assign lwd = word;
    generate if (PX32) begin : g_a
        assign lw = put & (px[1:0] == 2'd3);
        assign lwa = {slot, un, px[2]};
    end else begin : g_a
        assign lw = u_end;
        assign lwa = {slot, un};
    end endgenerate

    // ---- the sprite bits: of the first field's lines (sa, a byte for each unit, line after line), of the line before in this field (sb). The address of both stands since the unit before
    // ended, so what they hold is out when the unit ends. An even second field's first line has no row of the first field above it, and reads line k - 1 at line k.
    (* ram_style = "block" *) reg [7:0] sa [0:24299];
    reg  [7:0]  sb [0:127];
    reg  [7:0]  sa_q = 8'd0, sb_q = 8'd0;
    reg  [14:0] sa_a = 15'd0;
    wire        above = ~(first & ~f_f1);
    wire        sa_w = u_end & f_wv & ~f_sec;
    integer     i;
    initial begin for (i = 0; i < 24300; i = i + 1) sa[i] = 8'd0; for (i = 0; i < 128; i = i + 1) sb[i] = 8'd0; end
    always @(posedge clk) begin if (sa_w) sa[sa_a] <= byt; sa_q <= sa[sa_a]; end
    always @(posedge clk) begin if (u_end) sb[un] <= byt; sb_q <= sb[un]; end
    assign mw  = u_end;
    assign mwa = {slot, un};
    assign mwd = byt | (above ? sa_q : 8'd0) | (first ? 8'd0 : sb_q);

    // ---- the commands: a line when its last unit is full, the end after the last line
    wire        l_put  = l_fin & (px == 3'd0);
    wire        l_ok   = lines != 2'd3;
    wire        e_put  = f_fin & ~l_fin;
    wire        whole  = ~f_wv | f_sec;             // the buffer's last field
    wire        report = whole & (~lost | (bad == 2'd3));
    assign c_put = (l_put & l_ok) | e_put;
    assign c_in  = e_put ? {1'b1, buf_i, f_top, row[9:1], row[0] & ~f_wv, f_cols, ~f_wv, f_f1, report}
                         : {1'b0, buf_i, row, 3'd0, un, f_cols, ~f_wv & ~f_dbl, f_sec & f_fix & above & (row <= bot_1), first};
    assign quiet = (lines == 2'd0) & (ends == 2'd0) & ~l_fin & ~f_fin;

    always @(posedge clk) begin
        f_load <= 1'b0;
        if (ce28) begin hb_d <= hblank; vb_d <= vblank; end

        if (f_start) begin
            in_frame <= go;
            f_drop <= enable & ~go;
            if (enable & ~go & ~rst) n_drop <= n_drop + 8'd1;
            pair_open <= go & wv_n & ~sec_n;
            p_lace <= lace_e; p_f1 <= field1;
            f_wv <= wv_n; f_f1 <= field1; f_sec <= sec_n;
            f_load <= 1'b1;
            if (!sec_n) begin                       // the second field has the window of the first
                f_dbl <= dbl; f_fix <= mfix; lost <= 1'b0;
                f_x0 <= w_on ? {1'b0, win[8:0]} : dbl_x;
                f_y0 <= w_on ? {2'd0, win[16:9]} : dbl_y;
                f_top <= w_on ? 10'd0 : dbl_top;
                f_n <= !w_on ? 10'd540 - dbl_top : (w_n > w_max) ? w_max : w_n;
                f_cols <= (!w_on || w_cols > 7'd90) ? 7'd90 : w_cols;
                if (go && !have) begin
                    buf_i <= free[0] ? 2'd0 : free[1] ? 2'd1 : 2'd2;
                    have <= 1'b1;
                    frame_start_tgl <= ~frame_start_tgl;
                end
            end
        end
        if (f_load) begin                           // the line that starts with the frame is not counted, so this is in time
            y_skip <= f_y0; y_left <= f_n; first <= 1'b1; sa_a <= 15'd0;
            row <= {f_top[9:1], f_top[0] | (f_wv & f_f1)};
        end

        if (l_start) begin
            phase <= 1'b0; x_skip <= f_x0; un <= 7'd0; px <= 3'd0;
            if (in_frame & ~vblank & ~vb_d) begin
                if (y_skip != 10'd0) y_skip <= y_skip - 10'd1;
                else cap <= (y_left != 10'd0) & (f_cols != 7'd0);
            end
        end else if (ce28 & ~hblank) begin
            phase <= ~phase;
            if ((f_dbl | phase) && x_skip != 10'd0) x_skip <= x_skip - 10'd1;
        end
        if (put) begin
            acc <= word[LW-1:PB];
            sh <= byt[7:1];
            px <= px + 3'd1;
        end
        if (u_end) begin
            un <= un + 7'd1;
            if (sa_w | (f_sec & above)) sa_a <= sa_a + 15'd1;
        end
        if (l_end & cap) begin cap <= 1'b0; l_fin <= 1'b1; end
        if (l_put) begin
            l_fin <= 1'b0; first <= 1'b0;
            row <= row + (f_dbl ? 10'd1 : 10'd2);
            y_left <= y_left - 10'd1;
            if (l_ok) slot <= slot + 2'd1;
            else begin lost <= 1'b1; n_lost <= n_lost + 8'd1; end
        end

        if (f_end) begin
            in_frame <= 1'b0; f_drop <= 1'b0;
            if (in_frame) f_fin <= 1'b1;
            if (!l_end) cap <= 1'b0;
        end
        if (e_put) begin
            f_fin <= 1'b0;
            bot_1 <= {row[9:1], 1'b0};
            if (whole) begin
                if (report) begin have <= 1'b0; bad <= 2'd0; end
                else bad <= bad + 2'd1;
            end
        end
        lines <= lines + {1'b0, l_put & l_ok} - {1'b0, ln_ev};
        ends  <= ends + {1'b0, e_put} - {1'b0, en_ev};

        if (en_ev | (f_end & f_drop)) field_tgl <= ~field_tgl;
        if (en_ev & en_rep) begin
            done_buf <= en_buf; frame_done_tgl <= ~frame_done_tgl; frames <= frames + 16'd1;
        end

        if (rst) begin                              // the lines written so far lie in the buffer: the end tells the engine, without a report
            in_frame <= 1'b0; cap <= 1'b0; pair_open <= 1'b0; p_lace <= 1'b0; f_drop <= 1'b0;
            if (in_frame) begin f_fin <= 1'b1; lost <= 1'b1; bad <= 2'd0; end
        end
    end
endmodule

// The engine (ui_clk): one command after the other, each a number of rows; between two rows the port is idle for a few clocks, so the sectors get their turn in amiga_eport.v.
module amiga_fb_eng #(
    parameter integer PX32 = 0, LW = 128, LA = 9, CW = 33,
    parameter [26:0]  FB_BASE_W = 27'h0E80000,
    parameter integer BUF_LOG2 = 19
) (
    input  wire          clk, rst,
    input  wire          c_have,
    input  wire [CW-1:0] c,
    output wire          c_pop,
    output reg           ln_tgl = 1'b0,
    output reg           en_tgl = 1'b0,
    output reg           en_rep = 1'b0,
    output reg  [1:0]    en_buf = 2'd0,
    output wire          rd_en,
    output wire          rd_blk,                    // the word read is black
    output wire [LA-1:0] lra,
    input  wire [LW-1:0] lb_q,
    output wire [8:0]    mra,
    input  wire [7:0]    mk_q,
    output wire          a_valid,
    output wire [26:0]   a_addr,
    output wire [127:0]  a_data,
    output wire [15:0]   a_mask,
    input  wire          a_ready
);
    localparam integer GW = LA - 2;                 // a DDR2 word of the row
    localparam integer PW = PX32 ? 4 : 8;           // pixels of a word
    localparam integer AW = BUF_LOG2 - 3;
    localparam [2:0] IDLE = 3'd0, ROW = 3'd1, RUN = 3'd2, DRAIN = 3'd3, NOTE = 3'd4;

    wire        c_end = c[32];
    wire [1:0]  c_buf = c[31:30];
    wire [9:0]  c_a = c[29:20], c_b = c[19:10];
    wire [6:0]  c_cols = c[9:3];
    wire        c_f2 = c[2], c_f1 = c[1], c_f0 = c[0];

    reg  [2:0]  st = IDLE;
    reg  [9:0]  row = 10'd0;
    reg  [1:0]  pass = 2'd0;                        // a line: 0 the motion fix in the row above, 1 its row, 2 the row below; an end: b0 the parity noted
    reg  [GW-1:0] g = {GW{1'b0}};
    reg  [6:0]  to = 7'd0;                          // the row's words end at this unit
    reg  [1:0]  slot = 2'd0;                        // follows the slot of the capture: both count the lines queued

    // ---- the shape
    wire        s_need;
    wire [6:0]  s_from, s_to;
    amiga_fb_shape shape (.clk(clk), .buf_i(c_buf), .row(row), .top(c_a), .bot(c_b), .cols(c_cols), .need(s_need), .from(s_from), .to(s_to),
                          .note(st == NOTE), .par(c_f2 ? pass[0] : c_f1));

    // ---- the words: issue (g) -> p (the block RAMs are read) -> a queue of 4 at the port. The issue looks at the queue's level only, so the arbiter's answer ends in its pointers
    reg         p_v = 1'b0, p_fix = 1'b0, p_mean = 1'b0, p_own = 1'b0;
    reg  [GW-1:0] p_g = {GW{1'b0}};
    reg  [AW-1:0] p_a = {AW{1'b0}};
    (* ram_style = "distributed" *) reg [LW+PW+AW-1:0] o [0:3];
    reg  [1:0]  o_wp = 2'd0, o_rp = 2'd0;
    reg  [2:0]  o_n = 3'd0;
    wire [LW-1:0] o_d;
    wire [PW-1:0] o_k;                              // 1 = pixel not written
    wire [AW-1:0] o_a;
    assign {o_a, o_k, o_d} = o[o_rp];
    wire        go  = (st == RUN) & ((o_n + {2'd0, p_v}) < 3'd4);
    wire [GW-1:0] g_n = g + 1'b1;
    wire [6:0]  g_u, gn_u;                          // the unit of g / of g_n when that is a unit's first word
    wire        gn_first;
    wire [PW-1:0] sel;
    generate if (PX32) begin : g_u2
        assign g_u = g[7:1]; assign gn_u = g_n[7:1]; assign gn_first = ~g_n[0];
        assign sel = p_g[0] ? mk_q[7:4] : mk_q[3:0];
    end else begin : g_u1
        assign g_u = g; assign gn_u = g_n; assign gn_first = 1'b1;
        assign sel = mk_q;
    end endgenerate
    assign rd_en = go;
    assign rd_blk = c_end | (g_u >= c_b[6:0]);
    assign lra = {slot, g};
    assign mra = {slot, g_u};
    // a row has 90 or 180 words: 45 * row, then the word
    wire [12:0] r5  = {3'd0, row} + {1'b0, row, 2'b00};
    wire [15:0] r45 = {3'd0, r5} + {r5, 3'b000};
    wire [AW-1:0] row_a = PX32 ? {r45, 2'b00} : {r45, 1'b0};

    reg  [LW-1:0] pl [0:(1 << GW) - 1];             // the last line written: the line before in the field
    reg  [LW-1:0] pl_q;
    always @(posedge clk) if (p_v & p_own) pl[p_g] <= lb_q;
    always @(posedge clk) if (go) pl_q <= pl[g];

    wire [LW-1:0] ot = p_mean ? pl_q : lb_q;        // the mean of a word with itself is the word
    wire [LW-1:0] mean;
    genvar k;
    generate if (PX32) begin : g_m
        for (k = 0; k < LW / 8; k = k + 1) begin : m
            wire [8:0] s = {1'b0, lb_q[8*k +: 8]} + {1'b0, ot[8*k +: 8]};
            assign mean[8*k +: 8] = s[8:1];
        end
    end else begin : g_m
        for (k = 0; k < LW / 16; k = k + 1) begin : m
            wire [5:0] sr = {1'b0, lb_q[16*k+11 +: 5]} + {1'b0, ot[16*k+11 +: 5]};
            wire [6:0] sg = {1'b0, lb_q[16*k+5 +: 6]} + {1'b0, ot[16*k+5 +: 6]};
            wire [5:0] sl = {1'b0, lb_q[16*k +: 5]} + {1'b0, ot[16*k +: 5]};
            assign mean[16*k +: 16] = {sr[5:1], sg[6:1], sl[5:1]};
        end
    end endgenerate

    wire        push = p_v & ~(p_fix & (sel == {PW{1'b0}}));
    wire        pop = a_valid & a_ready;
    always @(posedge clk) if (push) o[o_wp] <= {p_a, p_fix ? ~sel : {PW{1'b0}}, mean};
    assign a_valid = o_n != 3'd0;
    wire [26-BUF_LOG2:0] base = FB_BASE_W[26:BUF_LOG2] + {{(25-BUF_LOG2){1'b0}}, c_buf};    // the command stands until its last word is taken
    assign a_addr = {base, o_a, 3'b000};
    generate if (PX32) begin : g_o
        for (k = 0; k < 4; k = k + 1) begin : o
            assign a_data[32*k +: 32] = {8'h00, o_d[24*k +: 24]};
            assign a_mask[4*k +: 4] = {4{o_k[k]}};
        end
    end else begin : g_o
        assign a_data = o_d;
        for (k = 0; k < 8; k = k + 1) begin : o
            assign a_mask[2*k +: 2] = {2{o_k[k]}};
        end
    end endgenerate

    // ---- the rows
    wire [6:0]  l_to = (pass == 2'd0) ? c_b[6:0] : c_cols;
    wire        need = c_end ? s_need : (l_to != 7'd0);
    wire        idle = ~p_v & (o_n == 3'd0);
    wire        row_done = (st == ROW && !need) || (st == DRAIN && idle);
    wire        l_more = (pass == 2'd0) || (pass == 2'd1 && c_f2);
    wire [9:0]  row_n = row + ((c_end & ~c_f2) ? 10'd2 : 10'd1);
    wire        e_more = row_n < 10'd540;
    wire        l_done = row_done & ~c_end & ~l_more;
    wire        e_done = (st == NOTE) & (~c_f2 | pass[0]);
    assign c_pop = (l_done | e_done) & ~rst;

    always @(posedge clk) begin
        case (st)
        IDLE: if (c_have) begin
            row  <= c_end ? {9'd0, ~c_f2 & c_f1} : c_f1 ? c_a - 10'd1 : c_a;
            pass <= {1'b0, ~c_end & ~c_f1};
            st   <= ROW;
        end
        ROW: if (need) begin
            g  <= PX32 ? {c_end ? s_from : 7'd0, 1'b0} : (c_end ? s_from : 7'd0);
            to <= c_end ? s_to : l_to;
            st <= RUN;
        end
        RUN: if (go) begin
            g <= g_n;
            if (gn_first && gn_u == to) st <= DRAIN;
        end
        DRAIN: ;
        default: begin
            pass[0] <= 1'b1;
        end
        endcase
        if (row_done) begin
            row <= row_n;
            if (c_end) begin st <= e_more ? ROW : NOTE; pass <= 2'd0; end
            else begin st <= l_more ? ROW : IDLE; pass <= pass + 2'd1; end
        end
        if (e_done) st <= IDLE;
        if (c_pop) begin
            if (c_end) begin en_tgl <= ~en_tgl; en_rep <= c_f0; en_buf <= c_buf; end
            else begin ln_tgl <= ~ln_tgl; slot <= slot + 2'd1; end
        end

        p_v <= go;
        if (go) begin
            p_g <= g;
            p_a <= row_a + {{(AW-GW){1'b0}}, g};
            p_fix <= ~c_end & (pass == 2'd0);
            p_mean <= ~c_end & (pass == 2'd0) & ~c_f0;
            p_own <= ~c_end & (pass != 2'd0);
        end
        if (push) o_wp <= o_wp + 2'd1;
        if (pop) o_rp <= o_rp + 2'd1;
        o_n <= o_n + {2'd0, push} - {2'd0, pop};
        if (rst) begin st <= IDLE; p_v <= 1'b0; o_n <= 3'd0; o_wp <= 2'd0; o_rp <= 2'd0; end     // the command at the head starts again
    end
endmodule

// The shape: for the rows of each parity of each buffer the rows and columns outside of which everything is black. At a frame's end every row is asked for: the part of the old shape that is
// not in the new one is written black (rows below and above the picture, columns right of it); then the new shape is noted. At power-up everything counts as written.
module amiga_fb_shape (
    input  wire       clk,
    input  wire [1:0] buf_i,
    input  wire [9:0] row,
    input  wire [9:0] top, bot,                     // the new shape: rows top .. bot - 1, columns 0 .. cols - 1
    input  wire [6:0] cols,
    output wire       need,                         // units from .. to - 1 of the row are to be written black
    output wire [6:0] from, to,
    input  wire       note,
    input  wire       par
);
    (* ram_style = "distributed" *) reg [26:0] s [0:7];
    integer i;
    initial for (i = 0; i < 8; i = i + 1) s[i] = {10'd0, 10'd540, 7'd90};
    wire [9:0] o_top, o_bot;
    assign {o_top, o_bot, to} = s[{buf_i, row[0]}];
    assign from = (row >= top && row < bot) ? cols : 7'd0;
    assign need = (row >= o_top) && (row < o_bot) && (from < to);
    always @(posedge clk) if (note) s[{buf_i, par}] <= {top, bot, cols};
endmodule
