// T259 D35: the ui_clk side of this file streams: it reads the line buffer in a pipeline into a FIFO of 4 words and a word leaves on every clock the
// e_ port arbiter grants it (a_ready = "taken in this clock", see amiga_eport.v in this directory); the line is acknowledged when its last word is taken.
// This is the A1200's own copy of cores/amiga/rtl/trx/amiga_fb.v (the difference: amiga_fb.diff).
// T85: the Amiga picture into a frame buffer in the DDR2 for the host's pixel layer (this copy: 32 bit per pixel, T136; 720 x 540 source
// pixels, scaled 2x by the layer to 1440 x 1080). Written for this project.
//
// Input: the raw 15 kHz stream of Denise (this copy: 24 bit RGB per 28 MHz tick, hblank, vblank, lace, field1); the
// pixel path of this module moves only on ce28 like the chipset; the hand-off pipeline (hd, the mask bytes mb*) moves on every sys_clk, on purpose: it finishes during a pause. A hires pixel is two ticks; a lores pixel
// is the same colour for two hires pixels, so the 720 columns are hires pixels. The window starts SKIP_X hires
// pixels after hblank ends and SKIP_Y lines after vblank ends and is 720 x 270 lines; every line is written
// to two rows (the layer scales both axes alike, so the lines are doubled here). In an interlaced screen (lace) the two fields are woven
// into one frame (T259 D30, discussion 172): a line of the field with field1 = f is written to the one row 2 y + f only, both fields go into the same
// buffer (the first field of a pair takes wb_idx and toggles frame_start_tgl, the second keeps the buffer and, with its lines written, toggles
// frame_done_tgl), so the layer shows the 2 x 270 rows steady. The rows of the field not yet written hold the previous frame's, until the first field of the pair ends: then every row of the window below its last line is written black (the bottom fill, below), and the second field writes black the rows of its own parity below its last line, so a field with fewer lines than the one before leaves no old lines.
// T270 D6-D8, D11-D13 (motion-adaptive weave, motion = the sprite, the correction per pixel): where Denise shows a sprite pixel (input spr, beside r/g/b, after the sprite / playfield priority), the first field's
// rows are corrected while the second field is written; everywhere else the buffer is the plain weave. sys_clk side: the sprite bits of an interlaced field line are collected 8 to a byte (the 8 pixels of one
// cols_w unit) and the bytes of a first field's line are kept in sa (90 bytes a line, 270 lines). When a second field's line is assembled, each of its bytes meets the byte of the first field's row above it (sa) and
// the byte of this field's line before (bp): the union of the three (this line, the line before, A's line) is the mask of the pixels to correct, kept in mk beside the line buffer (a slot of the line queue).
// ui_clk side: before the line's own row the words of that first-field row are written in which a pixel is in the mask, each channel of such a pixel the mean of this line and the line before (pl, the last line's
// words; for the first line this line alone); the other pixels of the word are not written: the data mask of the e_ port (a_mask, 1 = byte not written) holds them back, so they keep the first field's pixels.
// A word without a pixel in the mask is not written. The setting (T270 D12): weave 0 = every field alone (the path without interlace), mfix 0 = the plain weave, no correction.
// Pixels are packed little endian (this copy: see T136 below for the packing). A line is assembled in a
// line queue (four slots, at most three lines handed over and not yet written; a fourth is lost and counted in overruns) in sys_clk and written to the DDR2 in ui_clk through the e_ port (streamed, T259 D35).
// The application owns the choice of the buffer to write and the flip (amiga_regs); wb_idx is the buffer of
// the frame that starts next.
// T97 5.10 (this file is the A1200's own copy, cores/amiga1200/rtl/amiga_fb.diff): the crop window is not fixed. Where it starts (skip_x hires
// pixels after hblank, skip_y lines after vblank) and how big it is (cols_w words of 8 pixels, lines) are registers the application writes
// (it lands at the top left of the 720 x 540 buffer; the application sizes and positions the pixel layer) (amiga_regs 0D0..), quasi static in sys_clk; their defaults are the numbers of
// the fixed window, so a core application that writes none sees the Amiga core's picture. Nothing outside the window is written: the application
// clears the buffers when it moves the window. A line the source ends before the window is full is padded with black. The rows below the last line of a frame are written black too, inside the window only (rows up to 2 x lines, cols_w words), in every mode (the bottom fill).
// T136 (this copy): Lisa's 8 bits per channel, one 32-bit pixel {8'h00, R, G, B} (the A1200 pixel layer's format 2), 4 pixels to a
// 128-bit word, 180 words to a row of 720 (cols_w stays in units of 8 pixels: two words); the line buffer holds two rows of up to 256 words.
`timescale 1ns / 1ps
module amiga_fb #(
    parameter [26:0] FB_BASE_W = 27'h0E80000,       // word address of buffer 0 (DDR2 byte 0x1D00000)
    parameter [26:0] BUF_STRIDE_W = 27'h80000,      // words between buffers (byte 0x100000)
    parameter integer SKIP_X = 36,
    parameter integer SKIP_Y = 10,
    parameter integer COLS = 720,
    parameter integer LINES = 270
) (
    input  wire [8:0]  skip_x,
    input  wire [7:0]  skip_y,
    input  wire [6:0]  cols_w,
    input  wire [8:0]  lines,
    input  wire        sys_clk,
    input  wire        sys_rst,
    input  wire        ce28,
    input  wire [7:0]  r,
    input  wire [7:0]  g,
    input  wire [7:0]  b,
    input  wire        spr,                          // T270 D11: Denise shows a sprite pixel here (aligned with r / g / b)
    input  wire        hblank,
    input  wire        vblank,
    input  wire        lace,
    input  wire        field1,
    input  wire        weave,                        // T270 D12 (am_video.lace_cfg b0, sys_clk, quasi static): an interlaced field is woven into a pair; 0 = every field alone, as without interlace
    input  wire        mfix,                         // T270 D12 (lace_cfg b1): the motion fix (D13) in a woven screen; 0 = the plain weave
    input  wire        dbl,                          // T344: a doubled mode (DBLPAL, DBLNTSC, Multiscan: amiga_dbl.v): a pixel is one tick, a line goes to one row, no weave
    input  wire [9:0]  dbl_x,                        // its window: the first tick after hblank,
    input  wire [9:0]  dbl_y,                        // the first line after vblank,
    input  wire [9:0]  dbl_top,                      // the row of the buffer that line goes to (the rows above and below the lines of the stream are written black)
    input  wire        enable,
    output wire        quiet,                        // sys_clk: no line is on its way to the DDR2 (Freeze)
    input  wire [1:0]  wb_idx,                       // the buffer to write the next frame into (quasi static)
    output reg         frame_start_tgl = 1'b0,
    output reg         frame_done_tgl = 1'b0,                  // a frame is complete in the buffer: a doubled frame, or the second field of a woven pair
    output reg         field_tgl = 1'b0,                  // every field or frame is complete (the host's frame event: the field rate in an interlaced screen)
    output reg  [15:0] frames = 16'd0,
    output reg  [15:0] overruns = 16'd0,
    // ui_clk: writes to the e_ port (via amiga_eport client A)
    input  wire        ui_clk,
    input  wire        ui_rst,
    output wire        a_valid,
    output wire [26:0] a_addr,
    output wire [127:0] a_data,
    output wire [15:0] a_mask,                       // T270 D13: the DDR2 data mask of the word (1 = byte not written): the pixels of a correction word that keep the first field's value
    input  wire        a_ready                       // the command is taken in THIS clock (amiga_eport.v: a_valid & e_rdy)
);
    // ------------------------------------------------------------------ sys_clk side
    reg hb_d = 1'b1, vb_d = 1'b1;
    reg        phase = 1'b0;                          // 0: first tick of a hires pixel
    reg [11:0] xcnt = 12'd0;                          // hires pixels since hblank ended
    reg [9:0]  ly = 10'h3FF;                          // line index since vblank ended (-1 before the first line)
    reg        in_frame = 1'b0;
    reg        cap = 1'b0;                            // this line is in the window
    reg        tail = 1'b0;                           // the line ended inside a word: it is being padded
    reg [9:0]  cap_ly = 10'd0;
    reg [1:0]  fwb = 2'd0;                            // buffer of this frame
    reg        f_lace = 1'b0, f_f1 = 1'b0;            // lace and field1 as this frame started
    reg        pair_open = 1'b0, first_f1 = 1'b0;     // a first field is in the buffer fwb (written, not completed), its field1
    reg        second = 1'b0;                         // this frame is the second field of the pair
    reg [127:0] acc = 128'd0;
    reg [1:0]  pk = 2'd0;
    reg [7:0]  grp = 8'd0;
    reg [1:0]  wp = 2'd0;                             // line buffer slot being written (four slots; at most three handed over and not yet written)
    reg [2:0]  sent = 3'd0, done_c = 3'd0;            // lines handed over / lines the ui side has written (counts, modulo 8)
    reg        ack_d = 1'b0;
    wire [2:0] inflight = sent - done_c;
    reg [127:0] lb [0:1023];
    reg        ln_tgl = 1'b0;
    // T270 D13: the sprite mask, a bit per pixel
    reg        f_dbl = 1'b0;                          // T344: a doubled mode as this frame started
    reg [9:0]  f_dx = 10'd0, f_dy = 10'd0, f_dt = 10'd0;
    reg [9:0]  nrow = 10'd0;                          // the row after the last line handed over
    reg        fl_top = 1'b0, fl_bot = 1'b0;         // the black rows above / below are to be queued
    reg        q_fill [0:3];                          // the slot is no line: the rows q_row .. q_fend are written black
    reg [9:0]  q_fend [0:3];
    reg        q_step [0:3];                          // the fill writes every second row (the rows of the second field of a woven pair: its own parity)
    wire       lace_e = lace & weave & ~dbl;                 // an interlaced field that is woven
    wire       sec_n = lace_e && pair_open && (field1 != first_f1);   // the field that starts now is the second of the open pair
    reg        f_fix = 1'b0;                          // the motion fix as this field started
    reg        sp_ok = 1'b0;                          // this line is an interlaced window line (line 0 .. 269) with the motion fix: its sprite bits are kept and meet the mask of the other lines
    reg [7:0]  msh = 8'd0;                            // the sprite bits of the last pixels (the oldest in bit 0)
    reg [5:0]  hd = 6'd0;                             // hand-off delay: the last mask byte of the line is in mk
    reg [9:0]  kw_r = 10'd0;                          // the window line of this line, registered
    reg [14:0] kt1 = 15'd0, kt2 = 15'd0, kb = 15'd0;  // 90 * line: the first byte of the line in sa
    reg [3:0]  ini = 4'd0;                            // the counters are loaded from kb once it stands
    reg [14:0] wa = 15'd0, ra = 15'd0;                // the byte of sa this line writes (the first field) / reads (the second field: the first field's row above)
    reg [6:0]  mi = 7'd0;                             // the byte of the line
    reg        mb1 = 1'b0, mb2 = 1'b0, mb_ok1 = 1'b0, mb_ok2 = 1'b0, mb_wr1 = 1'b0;   // a mask byte is on its way (stage 1: the RAMs are read, stage 2: the union is written)
    reg [7:0]  mb_d1 = 8'd0, mb_d2 = 8'd0;
    reg [14:0] sa_wa1 = 15'd0, sa_ra1 = 15'd0;
    reg [6:0]  bp_a1 = 7'd0, mk_i1 = 7'd0, mk_i2 = 7'd0;
    reg [1:0]  mk_s1 = 2'd0, mk_s2 = 2'd0;
    reg [7:0]  sa_q = 8'd0, bp_q = 8'd0;
    reg [7:0]  sa [0:24299];                          // the sprite bits of the first field's lines: 270 lines of 90 bytes (8 pixels each)
    reg [7:0]  bp [0:127];                            // the sprite bits of the line before in this field
    reg [7:0]  mk [0:511];                            // the pixels to correct, four slots of 128 bytes (a slot of the line queue each)
    integer    ii;
    initial begin for (ii = 0; ii < 24300; ii = ii + 1) sa[ii] = 8'd0; for (ii = 0; ii < 128; ii = ii + 1) bp[ii] = 8'd0; for (ii = 0; ii < 512; ii = ii + 1) mk[ii] = 8'd0; end
    reg        q_corr [0:3];                          // the line has a correction pass
    reg        q_first [0:3];                         // the first line of the field: no line before it
    reg [9:0]  q_crow [0:3];                          // the row of the correction pass
    reg [9:0]  q_row [0:3];                           // the meta of the four slots, written before ln_tgl toggles
    reg        q_dbl [0:3];                           // the line goes to row and row + 1 (no interlace)
    reg [1:0]  q_wb [0:3];
    reg [7:0]  q_last [0:3];
    wire       ack_tgl;                               // from the ui side
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
    reg        waiting_last = 1'b0;

    assign quiet = (sent == done_c) && (hd == 6'd0) && !fl_bot && !fl_top;  // every line handed over is written (acknowledged), and no black fill is still to be queued

    wire [31:0] px32 = {8'h00, r, g, b};
    wire        ls = hb_d & ~hblank;                  // line start (this tick ends the blanking)
    wire        le = ~hb_d & hblank;                  // line end
    wire [9:0]  ly_new = (ly + 10'd1);
    wire        stp = f_dbl | phase;                  // this tick completes a pixel
    wire [9:0]  y0 = f_dbl ? f_dy : {2'd0, skip_y};
    wire [9:0]  y_end = y0 + (f_dbl ? 10'd540 - f_dt : {1'b0, lines});
    wire        win_new = in_frame & ~vblank & (ly_new >= y0) & (ly_new < y_end);
    wire [11:0] x0 = f_dbl ? {2'd0, f_dx} : {3'd0, skip_x};
    wire [11:0] x_end = x0 + (f_dbl ? 12'd720 : {2'd0, cols_w, 3'd0});
    wire        in_col = (xcnt >= x0) && (xcnt < x_end);
    wire [7:0]  grp_n = grp + 8'd1;
    wire [7:0]  words = f_dbl ? 8'd180 : {cols_w, 1'b0};               // words of 4 pixels in the window
    wire        row_full = (pk == 2'd0) && (grp == words);    // the window is complete
    wire [9:0]  k_w = cap_ly - y0;        // the window line of the line being handed over
    wire [9:0]  fb_n = (f_dbl || lines >= 9'd270) ? 10'd540 : {lines, 1'b0};   // the rows of the window end here (exclusive): the bottom fill stops before it
    wire [9:0]  n_row = f_dbl ? k_w + f_dt + 10'd1 : {k_w[8:0], 1'b0} + (f_lace ? (second ? (f_f1 ? 10'd3 : 10'd2) : (f_f1 ? 10'd2 : 10'd1)) : 10'd2);
    // The black rows are written once, not at every frame. (At every frame the fill of an NTSC frame, 78 rows, outlasts the vertical blanking under load; the next frame's start
    // then dropped the done, at every frame, and no picture came.) low0 / low1 is the height the even / odd rows are black below, in lines (the fields of a pair may differ by one; without
    // interlace a line is both rows); dirty[b]: buffer b still has older lines there. A frame that ends higher makes every buffer dirty; a longer one only moves its height.
    reg  [8:0]  low0 = 9'd0, low1 = 9'd0;
    reg         p1f = 1'b0;                           // the first field of this pair was filled: with the second's own rows the buffer is clean
    reg  [3:0]  dirty = 4'hF;
    reg  [8:0]  nln = 9'd0;                           // the lines handed over in this frame
    wire        e_row = ~f_lace | ~f_f1, o_row = ~f_lace | f_f1;      // this frame writes even / odd rows
    reg         fchk = 1'b0;                          // the frame has ended, its height is to be compared
    wire        k0 = (k_w == 10'd0);
    wire        a_none = ~f_f1 & k0;                  // no first-field row above the first line of an even second field
    wire [7:0] msh_px = {sp_ok & spr, msh[7:1]};      // the byte if this pixel is its last
    wire [7:0] msh_tl = {1'b0, msh[7:1]};             // the padding is no sprite
    always @(posedge sys_clk) begin                   // the first field's sprite bits, line by line; the line before's; the union
        if (mb1 && mb_wr1) sa[sa_wa1] <= mb_d1;
        sa_q <= sa[sa_ra1];
        if (mb1 && mb_ok1) bp[bp_a1] <= mb_d1;
        bp_q <= bp[bp_a1];
        if (mb2 && mb_ok2) mk[{mk_s2, mk_i2}] <= mb_d2 | (a_none ? 8'd0 : sa_q) | (k0 ? 8'd0 : bp_q);
    end

    always @(posedge sys_clk) begin
        ack_s <= {ack_s[0], ack_tgl};
        ack_d <= ack_s[1];
        if (ack_s[1] != ack_d) done_c <= done_c + 3'd1;     // the ui side toggles once for every line it has written
        hd <= {hd[4:0], 1'b0};
        mb1 <= 1'b0; mb2 <= mb1; mb_d2 <= mb_d1; mb_ok2 <= mb_ok1; mk_s2 <= mk_s1; mk_i2 <= mk_i1;
        kw_r <= k_w;                                  // 90 * the window line: the first byte of the line in sa, ready four clocks after the line starts (a byte is 16 ticks away at the least)
        kt1 <= {kw_r[8:0], 6'd0} + {kw_r[8:0], 4'd0}; kt2 <= {kw_r[8:0], 3'd0} + {kw_r[8:0], 1'b0}; kb <= kt1 + kt2;
        ini <= {ini[2:0], 1'b0};
        if (ini[3]) begin
            wa <= kb; ra <= f_f1 ? kb : kb - 15'd90; mi <= 7'd0;
        end
        if (ce28) begin
            hb_d <= hblank; vb_d <= vblank;
            if (vb_d && !vblank) begin                // frame start
                in_frame <= enable; ly <= 10'h3FF; cap <= 1'b0; tail <= 1'b0;
                f_lace <= lace_e; f_f1 <= field1; f_fix <= mfix;
                f_dbl <= dbl; f_dx <= dbl_x; f_dy <= dbl_y; f_dt <= dbl_top; nrow <= dbl ? dbl_top : (sec_n ? {9'd0, field1} : 10'd0);
                fl_top <= 1'b0; fl_bot <= 1'b0; fchk <= 1'b0; nln <= 9'd0; if (!sec_n) p1f <= 1'b0;
                if (lace_e && pair_open && field1 != first_f1) begin     // the opposite field of the open pair: the same buffer
                    second <= 1'b1; pair_open <= 1'b0;
                end else begin                        // a doubled frame, or the first field of a pair
                    second <= 1'b0; fwb <= wb_idx;
                    frame_start_tgl <= ~frame_start_tgl;
                    pair_open <= lace_e & enable; first_f1 <= field1;
                end
                waiting_last <= 1'b0;
            end else if (!vb_d && vblank) begin       // frame end: the last line may still be on its way
                if (in_frame) begin waiting_last <= 1'b1; fl_bot <= 1'b1; fchk <= 1'b1; fl_top <= f_dbl & (f_dt != 10'd0); end
                in_frame <= 1'b0; cap <= 1'b0;
            end
            if (ls) begin
                xcnt <= 12'd0; phase <= 1'b0; pk <= 2'd0; grp <= 8'd0; tail <= 1'b0;
                ini[0] <= 1'b1;
                if (!vblank && !(vb_d && !vblank)) begin
                    ly <= ly_new; cap <= win_new; cap_ly <= ly_new;
                    sp_ok <= f_lace & f_fix & win_new & ((ly_new - {2'd0, skip_y}) < 10'd270);
                end
            end else if (hblank && tail) begin        // the line ended inside a word: finish it with black
                acc <= {32'h0000, acc[127:32]};
                pk <= pk + 2'd1;
                msh <= msh_tl;
                if (pk == 2'd3) begin
                    lb[{wp, grp}] <= {32'h0000, acc[127:32]};
                    grp <= grp_n;
                    if (grp_n == words) tail <= 1'b0;
                    if (grp[0]) begin
                        mb1 <= 1'b1; mb_d1 <= msh_tl; mb_ok1 <= sp_ok; mb_wr1 <= sp_ok & ~second & (mi < 7'd90); sa_wa1 <= wa; sa_ra1 <= ra; bp_a1 <= mi; mk_s1 <= wp; mk_i1 <= mi;
                        wa <= wa + 15'd1; ra <= ra + 15'd1; mi <= mi + 7'd1;
                    end
                end
            end else if (!hblank) begin
                phase <= ~phase;
                if (stp) xcnt <= xcnt + 12'd1;
                if (stp && cap && in_col) begin
                    acc <= {px32, acc[127:32]};
                    pk <= pk + 2'd1;
                    if (pk == 2'd3) begin
                        lb[{wp, grp}] <= {px32, acc[127:32]};
                        grp <= grp + 8'd1;
                    end
                    msh <= msh_px;                // T270 D13: the sprite bit of this pixel; the eighth pixel of a byte completes it
                    if (pk == 2'd3 && grp[0]) begin
                        mb1 <= 1'b1; mb_d1 <= msh_px; mb_ok1 <= sp_ok; mb_wr1 <= sp_ok & ~second & (mi < 7'd90); sa_wa1 <= wa; sa_ra1 <= ra; bp_a1 <= mi; mk_s1 <= wp; mk_i1 <= mi;
                        wa <= wa + 15'd1; ra <= ra + 15'd1; mi <= mi + 7'd1;
                    end
                end
            end
            if (le && cap) begin
                cap <= 1'b0;
                if (!row_full) tail <= 1'b1;          // the window reaches past the line (the Minimig's line holds 753 hires pixels after its blanking): pad it with black, never leave a word unwritten
            end
            if ((le && cap && row_full) || (tail && hblank && pk == 2'd3 && grp_n == words)) hd[0] <= 1'b1;   // line complete: hand it to the ui side after the first field's row bits are in
        end
        // hand-off pipeline: hd[0] the last mask byte of the line is on its way (it is in mk three clocks later), hd[4] the line's flags, hd[5] the line goes to the queue
        if (hd[4]) begin
            q_corr[wp] <= second & f_lace & f_fix & ~a_none; q_first[wp] <= k0;
        end
        if (hd[5]) begin
            if (inflight == 3'd3) overruns <= overruns + 16'd1;     // three lines wait for the DDR2: this one is lost (the slot is written again by the next line)
            else begin
                q_row[wp] <= f_dbl ? k_w + f_dt : {k_w[8:0], 1'b0} + ((f_lace && f_f1) ? 10'd1 : 10'd0);
                nrow <= n_row;   // the next row that is not this line's: the row after its pair; woven: after its own row (a first field's fill takes every row from there, the second field's its own parity)
                nln <= k_w[8:0] + 9'd1;
                q_fill[wp] <= 1'b0;
                q_crow[wp] <= {k_w[8:0], 1'b0} + (f_f1 ? 10'd0 : 10'h3FF);
                q_dbl[wp] <= ~f_lace & ~f_dbl;
                q_wb[wp] <= fwb;
                q_last[wp] <= (words == 8'd0) ? 8'd0 : words - 8'd1;
                ln_tgl <= ~ln_tgl; sent <= sent + 3'd1; wp <= wp + 2'd1;
            end
        end
        // T344: the rows the frame has no line for, black, after the last line (every mode, since the bottom fill; the slot wp holds no line then; the rows above the first line of a doubled mode come first: before the first line there is no time: 66 rows take longer than the queue holds)
        if (fchk && !cap && !tail && hd == 6'd0) begin       // the last line is handed over: is the picture lower than what the buffers are black below?
            fchk <= 1'b0;
            if (f_dbl) begin low0 <= 9'd270; low1 <= 9'd270; dirty <= 4'hF; end
            else begin
                if ((e_row && nln < low0) || (o_row && nln < low1)) dirty <= 4'hF;
                if (e_row) low0 <= nln;
                if (o_row) low1 <= nln;
            end
        end
        if ((fl_top || fl_bot) && !fchk && !cap && !tail && hd == 6'd0 && inflight != 3'd3) begin
          if (!fl_top && (nrow >= fb_n || (!f_dbl && !dirty[fwb]) || (!f_dbl && words == 8'd0))) fl_bot <= 1'b0;                 // the last row is there, or the window has no width (looked at here: the last line may be handed over after the frame's end)
          else begin
            q_fill[wp] <= 1'b1; q_corr[wp] <= 1'b0; q_dbl[wp] <= 1'b0; q_wb[wp] <= fwb; q_step[wp] <= second; q_last[wp] <= words - 8'd1;
            q_row[wp] <= fl_top ? 10'd0 : nrow; q_fend[wp] <= fl_top ? f_dt - 10'd1 : fb_n - 10'd1;
            if (fl_top) fl_top <= 1'b0; else fl_bot <= 1'b0;
            if (!fl_top && !f_dbl) begin
                if (!f_lace || (second && p1f)) dirty[fwb] <= 1'b0;
                p1f <= f_lace & ~second;
            end
            ln_tgl <= ~ln_tgl; sent <= sent + 3'd1; wp <= wp + 2'd1;
          end
        end
        // frame done: all lines written (acknowledged by the ui side)
        if (waiting_last && !fl_top && !fl_bot && sent == done_c && hd == 6'd0) begin
            waiting_last <= 1'b0;
            field_tgl <= ~field_tgl;
            if (!f_lace || second) begin
                frame_done_tgl <= ~frame_done_tgl;
                frames <= frames + 16'd1;
            end
        end
        if (sys_rst) begin in_frame <= 1'b0; fl_top <= 1'b0; fl_bot <= 1'b0; waiting_last <= 1'b0; cap <= 1'b0; tail <= 1'b0; end
    end

    // ------------------------------------------------------------------ ui_clk side
    (* ASYNC_REG = "TRUE" *) reg [2:0] ln_s = 3'b000;
    reg        ack_r = 1'b0;
    assign ack_tgl = ack_r;
    reg [127:0] lb_q = 128'd0;
    reg [127:0] pl_q = 128'd0;
    reg [7:0]  mk_q = 8'd0;                           // T270 D13: the pixels to correct in the two words read (a byte: 8 pixels)
    reg [8:0]  mk_a = 9'd0;
    reg [127:0] pl [0:255];                           // T270 D8: the words of the last line written (the line before a second field's line)
    reg [9:0]  rd_a = 10'd0;
    reg [7:0]  rd_g = 8'd0;
    reg [2:0]  us = 3'd0;
    reg [7:0]  ug = 8'd0;
    reg        rep = 1'b0;
    reg        iss_done = 1'b0;                       // every word of the line's rows is read out of lb
    reg        u_dbl = 1'b1;                          // the line goes to two rows (not interlaced)
    reg        pre = 1'b0;                            // the correction pass: the words of the first field's row above inside the mask
    reg        u_first = 1'b0;                        // the first line of the field: the correction is this line alone
    reg [9:0]  u_row = 10'd0;
    reg [9:0]  crow = 10'd0;                          // the row being written
    reg [1:0]  u_wb = 2'd0;
    reg [1:0]  u_slot = 2'd0, rp = 2'd0;               // slot being written / next slot to write
    reg [2:0]  pend = 3'd0;                           // lines handed over and not yet written (every toggle of ln_tgl is counted, in any state)
    reg        fin = 1'b0;
    reg        u_fill = 1'b0;                         // T344: the rows crow .. u_fend are written black
    reg [9:0]  u_fend = 10'd0;
    reg        u_step = 1'b0;                         // the fill writes every second row
    reg        p1_z = 1'b0, p2_z = 1'b0;             // the word is black
    wire       ln_edge = ln_s[2] != ln_s[1];
    reg [7:0]  u_last = 8'd179;
    localparam U_IDLE = 3'd0, U_RUN = 3'd1;
    wire [26:0] buf_w = FB_BASE_W + (u_wb == 2'd0 ? 27'd0 : (u_wb == 2'd1 ? BUF_STRIDE_W :
                        (u_wb == 2'd2 ? {BUF_STRIDE_W[25:0], 1'b0} : {BUF_STRIDE_W[25:0], 1'b0} + BUF_STRIDE_W)));
    // 1,440 16-bit words per row (720 pixels of 4 bytes): 1024 + 256 + 128 + 32
    wire [26:0] row_w = ({17'd0, crow} << 10) + ({17'd0, crow} << 8) + ({17'd0, crow} << 7) + ({17'd0, crow} << 5);
    // T259 D35: the words stream out. A block RAM read pipeline (rd_a -> lb_q, two clocks, p1 / p2) feeds a 4-entry queue whose head
    // is a_valid / a_addr / a_data; a_ready = taken in THIS clock (amiga_eport.v passes the arbiter's e_rdy), so a word can go every clock
    // the arbiter grants the e_ port. The line is acknowledged when every word of its rows is taken (the same meaning as before).
    reg         p1 = 1'b0, p2 = 1'b0;
    reg         p1_m = 1'b0, p2_m = 1'b0;             // the word is the mean of lb_q and pl_q (a correction word, not the first line)
    reg         p1_w = 1'b0, p2_w = 1'b0;             // the word is a line's own word: it goes to pl
    reg         p1_c = 1'b0, p2_c = 1'b0;             // the word is a correction word: only the pixels in the mask go out (a_mask), none: the word is dropped
    reg [7:0]   p1_g = 8'd0, p2_g = 8'd0;
    reg [26:0]  p1_a = 27'd0, p2_a = 27'd0;
    reg [127:0] f_d [0:3];
    reg [26:0]  f_a [0:3];
    reg [15:0]  f_m [0:3];
    reg [1:0]   f_wp = 2'd0, f_rp = 2'd0;
    reg [2:0]   f_n = 3'd0;
    assign a_valid = f_n != 3'd0;
    assign a_addr  = f_a[f_rp];
    assign a_data  = f_d[f_rp];
    assign a_mask  = f_m[f_rp];
    wire        pop  = a_valid & a_ready;
    wire [3:0]  cm4 = p2_g[0] ? mk_q[7:4] : mk_q[3:0];                  // the four pixels of the word that are in the mask
    wire [15:0] cmask = {{4{~cm4[3]}}, {4{~cm4[2]}}, {4{~cm4[1]}}, {4{~cm4[0]}}};   // 1 = byte not written
    wire        push = p2 & ~(p2_c & (cm4 == 4'd0));
    wire        room = (f_n + {2'd0, p1} + {2'd0, p2}) < 3'd4;
    // the mean of two words, every byte lane (the pixel is {8'h00, R, G, B}: the zero byte stays zero)
    wire [127:0] mean_w;
    genvar gi;
    generate for (gi = 0; gi < 16; gi = gi + 1) begin : mn
        assign mean_w[8*gi +: 8] = ({1'b0, lb_q[8*gi +: 8]} + {1'b0, pl_q[8*gi +: 8]}) >> 1;
    end endgenerate

    always @(posedge ui_clk) begin                    // the previous line's words: written by a line's own pass, read by the next line's correction pass
        if (push && p2_w) pl[p2_g] <= lb_q;
        pl_q <= pl[rd_g];
    end

    always @(posedge ui_clk) begin
        ln_s <= {ln_s[1:0], ln_tgl};
        lb_q <= lb[rd_a];
        mk_q <= mk[mk_a];
        fin <= 1'b0;
        pend <= pend + {2'd0, ln_edge} - {2'd0, fin};
        p1 <= 1'b0; p2 <= p1; p2_z <= p1_z; p2_a <= p1_a; p2_m <= p1_m; p2_w <= p1_w; p2_c <= p1_c; p2_g <= p1_g;
        if (push) begin f_d[f_wp] <= p2_z ? 128'd0 : p2_m ? mean_w : lb_q; f_a[f_wp] <= p2_a; f_m[f_wp] <= p2_c ? cmask : 16'h0000; f_wp <= f_wp + 2'd1; end
        if (pop) f_rp <= f_rp + 2'd1;
        f_n <= f_n + {2'd0, push} - {2'd0, pop};
        if (ui_rst) begin
            us <= U_IDLE; f_n <= 3'd0; f_wp <= 2'd0; f_rp <= 2'd0; p1 <= 1'b0; p2 <= 1'b0;
        end else case (us)
        U_IDLE: if (pend != 3'd0 && !fin) begin
            u_row <= q_row[rp]; u_wb <= q_wb[rp]; u_slot <= rp; u_dbl <= q_dbl[rp]; rep <= 1'b0; ug <= 8'd0;
            u_last <= q_last[rp]; iss_done <= 1'b0;
            u_fill <= q_fill[rp]; u_fend <= q_fend[rp]; u_step <= q_step[rp];
            pre <= q_corr[rp]; u_first <= q_first[rp];
            crow <= q_corr[rp] ? q_crow[rp] : q_row[rp];
            us <= U_RUN;
        end
        U_RUN: begin
            if (pre) begin                            // the first field's row above: every word is read with its mask byte; a word without a pixel in the mask is dropped at the FIFO
                if (room) begin
                    if (crow < 10'd540) begin
                        rd_a <= {u_slot, ug}; mk_a <= {u_slot, ug[7:1]}; rd_g <= ug; p1 <= 1'b1; p1_a <= buf_w + row_w + {16'd0, ug, 3'd0};
                        p1_m <= ~u_first; p1_w <= 1'b0; p1_c <= 1'b1; p1_g <= ug; p1_z <= 1'b0;
                    end
                    if (ug == u_last) begin ug <= 8'd0; pre <= 1'b0; crow <= u_row; end
                    else ug <= ug + 8'd1;
                end
            end else begin
                if (!iss_done && room) begin
                    if (crow < 10'd540) begin
                        rd_a <= {u_slot, ug}; p1 <= 1'b1; p1_a <= buf_w + row_w + {16'd0, ug, 3'd0};
                        p1_m <= 1'b0; p1_w <= ~u_fill; p1_c <= 1'b0; p1_g <= ug; p1_z <= u_fill;
                    end
                    if (ug == u_last) begin
                        ug <= 8'd0;
                        if (u_fill && (crow + (u_step ? 10'd2 : 10'd1)) <= u_fend) crow <= crow + (u_step ? 10'd2 : 10'd1);
                        else if (!rep && u_dbl) begin rep <= 1'b1; crow <= crow + 10'd1; end else iss_done <= 1'b1;
                    end else ug <= ug + 8'd1;
                end
                if (iss_done && f_n == 3'd0 && !p1 && !p2) begin
                    ack_r <= ~ack_r; rp <= rp + 2'd1; fin <= 1'b1; us <= U_IDLE;
                end
            end
        end
        default: us <= U_IDLE;
        endcase
    end
endmodule
