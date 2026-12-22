// T270 S10-S12, S17, S20, S21 (D6-D8, D11-D13: motion-adaptive weave, motion = the sprite, the correction per pixel, the three values of the setting): the real amiga_fb (A500; -DA1200 the A1200's copy, a window of 240 x 60) on a synthetic interlaced Denise stream whose
// pixels are known per (field, line, pixel): a background that names field and line (every line its own colour, one-pixel lines in one field only), a sprite (16 x 8 white pixels, the input spr set on
// exactly its pixels), one-pixel text (yellow pixels, 4 lines, in one field only) and a drag outline (cyan, a 48 x 24 frame, a new place in every field), the last two with spr clear. The DDR2 side is a
// full pixel store; after every pair of fields the buffer is compared pixel by pixel with a model written from the spec:
//   own rows of the second field B = B's line k; a row of the first field A (A line y) between B's lines k - 1 and k: a PIXEL (D13) that is a sprite pixel in A's line y, in B's line k - 1
//   or in B's line k becomes the mean of B's lines k - 1 and k per channel (B's line 0 alone for k = 0), every other pixel stays A's own; the A row below B's last line is A's.
// and explicit: S10 three identical pairs - the buffer is the plain weave and every row is written exactly once (no correction word); S11 the sprite at a new x in every field - no sprite pixel at A's place in
// A's rows, the sprite at B's place on both parities; S12 the sprite stands still - its blocks stay interpolated (the sprite is shown), nothing else; then gone - the plain weave; S17 text in one field only and
// the outline moving between the fields: no correction word, the text and the outline untouched; the sprite moving 16 pixels a field (at an x that is not a multiple of 16, text and outline in the picture too):
// the model, no sprite pixel at A's place, the sprite at B's place; the sprite stops and goes. Run twice (and with -DSHORT: the line ends 3 pixels inside the window): the pairs start with the even field, then
// (after a field without interlace) with the odd one. The input spr stands in for Denise's spr_o: it is set on the same ticks as the sprite's pixels, as spr_o is
// (registered on ce28 beside the colour RAM read, denise.v); no bench sends a sprite through Denise into amiga_fb - the board (S18) is that proof.
// S20 (D13): one-pixel text in the same 16-pixel block as the sprite, beside it and not under it, in both fields, stays untouched. S21 (D12): lace_cfg b1 = 0 (mfix) with a moving sprite: the plain weave,
// no correction word; lace_cfg b0 = 0 (weave): every interlaced field alone, each line to two rows of its own buffer (the path without interlace). -DOLD runs the file before D13 (no weave, mfix, a_mask).
`timescale 1ns / 1ps
module tb_madi;
    reg clk = 1'b0;
    always #5 clk = ~clk;
`ifdef A1200
    localparam NPX = 240, NL = 60, SX = 8, SY = 4, PPW = 4, RSTR = 1440, UPP = 2, Y0 = 20;
    localparam [26:0] W0 = 27'h2000000, BW = 27'h100000;
`else
    localparam NPX = 720, NL = 270, SX = 36, SY = 10, PPW = 8, RSTR = 720, UPP = 1, Y0 = 40;
    localparam [26:0] W0 = 27'd0, BW = 27'h80000;
`endif
`ifdef SHORT
    localparam TR = 3, ACT = 2 * (SX + NPX - TR) + 2;   // the board's Minimig line: it ends TR pixels inside the window (the tail pads them)
`else
    localparam TR = 0, ACT = 2 * (SX + NPX) + 8;
`endif
    `ifdef A1200
    localparam BPP = 4;
`else
    localparam BPP = 2;
`endif
    localparam HB = 40, NBLK = NPX / 16, WPR = NPX / PPW;
    reg hblank = 1'b1, vblank = 1'b1, lace = 1'b0, field1 = 1'b0;
    reg [3:0] r4 = 4'd0, g4 = 4'd0, b4 = 4'd0;
    reg spr = 1'b0;
    reg weave = 1'b1, mfix = 1'b1;
    reg [1:0] wb_idx = 2'd0;
    wire fstart, fdone, ftgl, a_valid, quiet;
    wire [26:0] a_addr; wire [127:0] a_data; wire [15:0] overruns; wire [15:0] a_mask;
`ifdef OLD
    assign a_mask = 16'd0;
`define NEWP
`else
`define NEWP , .dbl(1'b0), .dbl_x(10'd0), .dbl_y(10'd0), .dbl_top(10'd0), .weave(weave), .mfix(mfix), .a_mask(a_mask)
`endif
    reg  [7:0] lfsr = 8'h5A;
    always @(posedge clk) lfsr <= {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};
    wire a_ready = a_valid & (lfsr[1:0] != 2'd0);
`ifdef A1200
    amiga_fb #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dut (.skip_x(9'(SX)), .skip_y(8'(SY)), .cols_w(7'(NPX / 8)), .lines(9'(NL)),
        .sys_clk(clk), .sys_rst(1'b0), .ce28(1'b1), .r({r4, r4}), .g({g4, g4}), .b({b4, b4}), .spr(spr), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
`else
    amiga_fb #(.FB_BASE_W(W0), .BUF_STRIDE_W(BW)) dut (
        .sys_clk(clk), .sys_rst(1'b0), .ce28(1'b1), .r(r4), .g(g4), .b(b4), .spr(spr), .hblank(hblank), .vblank(vblank), .lace(lace), .field1(field1),
`endif
        .enable(1'b1), .quiet(quiet), .wb_idx(wb_idx), .frame_start_tgl(fstart), .frame_done_tgl(fdone), .field_tgl(ftgl), .frames(), .overruns(overruns),
        .ui_clk(clk), .ui_rst(1'b0), .a_valid(a_valid), .a_addr(a_addr), .a_data(a_data), .a_ready(a_ready) `NEWP);

    // ---------------------------------------------------------------- the stimulus: the pixel of (field gf, window line y, window pixel p)
    integer par [0:127];          // field1 of the field
    integer bxs [0:127];          // x of the sprite in the field (pixels), -1 none
    integer txs [0:127];          // one-pixel text in the field
    integer ols [0:127];          // x of the drag outline in the field (pixels), -1 none
    integer t2s [0:127];          // x of one-pixel text beside the pointer (the sprite's lines, spr clear), -1 none
    localparam TY = 10, OY = Y0 + 12;  // text lines TY .. TY + 3, outline lines OY .. OY + 23 (below the sprite's lines Y0 .. Y0 + 7)
    function sp(input integer gf, input integer y, input integer p);   // Denise shows a sprite pixel
        sp = (bxs[gf] >= 0 && p >= bxs[gf] && p < bxs[gf] + 16 && y >= Y0 && y < Y0 + 8);
    endfunction
    function spm(input integer gf, input integer y, input integer p);   // the sprite mask of the pixel as the writer keeps it: the tail of a short line has none (the A1200 pads black) or the last pixel's (the A500 repeats it)
`ifdef A1200
        spm = (p < NPX - TR) && sp(gf, y, p);
`else
        spm = sp(gf, y, (p >= NPX - TR) ? NPX - TR - 1 : p);
`endif
    endfunction
    function [11:0] px12(input integer gf, input integer y, input integer p);
        reg [3:0] cr, cg, cb; reg [8:0] yy; reg f;
        begin
            yy = y; f = par[gf];
            cr = yy[3:0]; cg = {f, yy[6:4]}; cb = {2'b10, yy[8:7]};
            if (txs[gf] != 0 && y >= TY && y < TY + 4 && p >= 100 && p < 140 && p % 3 == 0) begin cr = 4'hF; cg = 4'hF; cb = 4'h0; end
            if (ols[gf] >= 0 && p >= ols[gf] && p < ols[gf] + 48 && y >= OY && y < OY + 24 &&
                (p == ols[gf] || p == ols[gf] + 47 || y == OY || y == OY + 23)) begin cr = 4'h0; cg = 4'hF; cb = 4'hF; end
            if (t2s[gf] >= 0 && p == t2s[gf] && y >= Y0 && y < Y0 + 8) begin cr = 4'hF; cg = 4'hF; cb = 4'h0; end
            if (sp(gf, y, p)) begin cr = 4'hF; cg = 4'hF; cb = 4'hF; end
            px12 = {cr, cg, cb};
        end
    endfunction
    function [31:0] pk(input [11:0] c);       // the pixel as the writer stores it
        reg [3:0] cr, cg, cb;
        begin
            cr = c[11:8]; cg = c[7:4]; cb = c[3:0];
`ifdef A1200
            pk = {8'h00, cr, cr, cg, cg, cb, cb};
`else
            pk = {16'd0, cr, cr[3], cg, cg[3:2], cb, cb[3]};
`endif
        end
    endfunction
    function [31:0] pxs(input integer gf, input integer y, input integer p);   // the tail: black for the A1200, the last pixel repeated for the A500 (the model of the code)
`ifdef A1200
        pxs = (p >= NPX - TR) ? 32'd0 : pk(px12(gf, y, p));
`else
        pxs = pk(px12(gf, y, (p >= NPX - TR) ? NPX - TR - 1 : p));
`endif
    endfunction
    function [31:0] mean2(input [31:0] a, input [31:0] b);
`ifdef A1200
        reg [8:0] rr, gg, bb;
        begin
            rr = {1'b0, a[23:16]} + {1'b0, b[23:16]}; gg = {1'b0, a[15:8]} + {1'b0, b[15:8]}; bb = {1'b0, a[7:0]} + {1'b0, b[7:0]};
            mean2 = {8'h00, rr[8:1], gg[8:1], bb[8:1]};
        end
`else
        reg [5:0] rr, bb; reg [6:0] gg;
        begin
            rr = {1'b0, a[15:11]} + {1'b0, b[15:11]}; gg = {1'b0, a[10:5]} + {1'b0, b[10:5]}; bb = {1'b0, a[4:0]} + {1'b0, b[4:0]};
            mean2 = {16'd0, rr[5:1], gg[6:1], bb[5:1]};
        end
`endif
    endfunction

    // one field: 20 blank lines, then SY + NL + 5 lines of ACT active ticks; the pixel of window pixel p is on the ticks 2 (SX + p) + 2 and + 3 of the line
    task field(input l, input f, input integer gf);
        integer ln, t, x, y, p;
        reg [11:0] c;
        begin
            lace = l; field1 = f;
            vblank = 1'b1; hblank = 1'b1;
            repeat (20 * (ACT + HB)) @(posedge clk);
            #1 vblank = 1'b0;
            repeat (100) @(posedge clk);
            #1;
            for (ln = 0; ln < SY + NL + 5; ln = ln + 1) begin
                hblank = 1'b0; y = ln - SY;
                for (t = 0; t < ACT; t = t + 1) begin
                    x = (t >= 2) ? ((t - 2) >> 1) : 0; p = x - SX;
                    if (y >= 0 && y < NL && p >= 0 && p < NPX) c = px12(gf, y, p); else c = {4'd0, 4'd9, 4'd5};
                    r4 = c[11:8]; g4 = c[7:4]; b4 = c[3:0];
                    spr = (y >= 0 && y < NL && p >= 0 && p < NPX) ? sp(gf, y, p) : 1'b0;
                    @(posedge clk); #1;
                end
                hblank = 1'b1;
                repeat (HB) @(posedge clk);
                #1;
            end
            vblank = 1'b1;
            repeat (3000) @(posedge clk);
        end
    endtask
    task settle; repeat (8000) @(posedge clk); endtask

    // ---------------------------------------------------------------- the DDR2 side: a pixel store of the three buffers, and the words written to each row
    reg [31:0] pm [0:3*540*720-1];
    integer    wrow [0:3*540-1];
    integer wtot = 0, i;
    initial begin for (i = 0; i < 3 * 540 * 720; i = i + 1) pm[i] = 32'd0; for (i = 0; i < 3 * 540; i = i + 1) wrow[i] = 0; end
    reg [26:0] off, bufw; integer bufn, wr, wc, q, bi;
    always @(posedge clk) if (a_valid && a_ready) begin
        off = a_addr - W0; bufn = off / BW; bufw = off % BW; wr = bufw / RSTR; wc = (bufw % RSTR) / UPP;
        wtot = wtot + 1;
        wrow[bufn * 540 + wr] = wrow[bufn * 540 + wr] + 1;
        for (q = 0; q < PPW; q = q + 1) for (bi = 0; bi < BPP; bi = bi + 1)       // a_mask: 1 = the byte is not written (the DDR2's data mask)
            if (!a_mask[BPP * q + bi]) pm[(bufn * 540 + wr) * 720 + wc + q][8 * bi +: 8] = a_data[8 * (BPP * q + bi) +: 8];
    end

    // ---------------------------------------------------------------- the model
    integer errors = 0;
    // every row of the window for the A1200's small window; for the A500's 270 lines the rows around the block (lines Y0 - 3 .. Y0 + 11) and every 13th row (the simulation is slow)
    function selrow(input integer rr);
        selrow = (NL <= 100) || ((rr / 2) >= Y0 - 3 && (rr / 2) < Y0 + 12) || (rr % 13 == 0) || rr >= 2 * NL - 3;
    endfunction
    task check_pair(input integer bn, input integer ga, input integer gb, input integer plain, input integer once, input [8*40-1:0] what);
        integer rr, y, k, p, bad, pb, nrow; reg [31:0] e, got; integer wbad, firstr, firstp; reg [31:0] firste;
        begin
            pb = par[gb]; bad = 0; wbad = 0; firstr = -1; firstp = -1; nrow = 0;
            for (rr = 0; rr < 2 * NL; rr = rr + 1) begin
                if (once && wrow[bn * 540 + rr] != WPR) wbad = wbad + 1;
                if (selrow(rr)) begin
                    nrow = nrow + 1;
                    y = rr / 2; k = (rr + 1 - pb) / 2;       // for a row of the first field: its A line and the B line below it
                    for (p = 0; p < NPX; p = p + 1) begin
                        if (rr % 2 == pb) e = pxs(gb, rr / 2, p);
                        else begin
                            e = pxs(ga, y, p);
                            if (!plain && k < NL) begin
                                if (spm(ga, y, p) | spm(gb, k, p) | (k > 0 ? spm(gb, k - 1, p) : 1'b0))
                                    e = (k == 0) ? pxs(gb, 0, p) : mean2(pxs(gb, k - 1, p), pxs(gb, k, p));
                            end
                        end
                        got = pm[(bn * 540 + rr) * 720 + p];
                        if (got !== e) begin bad = bad + 1; if (firstr < 0) begin firstr = rr; firstp = p; firste = e; end end
                    end
                end
            end
            if (bad != 0 || wbad != 0) begin
                errors = errors + 1;
                $display("FAIL %0s: %0d pixels differ from the model (first: row %0d pixel %0d, got %h want %h), %0d rows not written exactly once", what, bad, firstr, firstp,
                         pm[(bn * 540 + (firstr < 0 ? 0 : firstr)) * 720 + (firstp < 0 ? 0 : firstp)], firste, wbad);
            end else $display("ok   %0s: %0d rows x %0d pixels equal the model%s%s", what, nrow, NPX, plain != 0 ? ", a plain weave" : "", once != 0 ? ", every row written once" : "");
        end
    endtask
    // the explicit S11 / S17 view of a pair: the sprite at B's place only
    task check_blocks(input integer bn, input integer ga, input integer gb, input [8*40-1:0] what);
        integer k, pb, xb, bad, p; reg [31:0] w;
        begin
            pb = par[gb]; bad = 0; xb = bxs[gb] + 8; w = pk(12'hFFF);
            for (k = 0; k < NL; k = k + 1) begin
                // B's own rows: the sprite stands at B's place in B's lines Y0 .. Y0 + 7 and nowhere in the others
                if ((pm[(bn * 540 + 2 * k + pb) * 720 + xb] === w) != (k >= Y0 && k < Y0 + 8)) bad = bad + 1;
                // the first field's rows: no sprite pixel at A's place anywhere (every pixel of A's extent that B's extent does not cover)
                for (p = bxs[ga]; p < bxs[ga] + 16; p = p + 1)
                    if ((p < bxs[gb] || p >= bxs[gb] + 16) && pm[(bn * 540 + 2 * k + (1 - pb)) * 720 + p] === w) bad = bad + 1;
                // the first field's row between two sprite lines of B (B lines k - 1 and k both in the sprite): the sprite, on this parity too
                if (k > Y0 && k < Y0 + 8 && pm[(bn * 540 + 2 * k + pb - 1) * 720 + xb] !== w) bad = bad + 1;
            end
            if (bad != 0) begin errors = errors + 1; $display("FAIL %0s: the sprite is not at B's place only (%0d pixels)", what, bad); end
            else $display("ok   %0s: no sprite pixel at A's place (x %0d .. %0d), the sprite at B's place (x %0d) on both parities", what, bxs[ga], bxs[ga] + 15, xb);
        end
    endtask
    // text and outline stand untouched at their own rows (the A rows too: no correction, so the A field's text is in A's rows)
    task check_marks(input integer bn, input integer ga, input integer gb, input [8*40-1:0] what);
        integer k, pb, bad, p, f, g; reg [31:0] w;
        begin
            pb = par[gb]; bad = 0;
            for (f = 0; f < 2; f = f + 1) begin
                g = f ? gb : ga;
                for (k = 0; k < NL; k = k + 1) for (p = 0; p < NPX; p = p + 1)
                    if ((txs[g] != 0 && k >= TY && k < TY + 4) || (ols[g] >= 0 && k >= OY && k < OY + 24 && p >= ols[g] && p < ols[g] + 48)) begin
                        w = pxs(g, k, p);
                        if (pm[(bn * 540 + 2 * k + (f ? pb : 1 - pb)) * 720 + p] !== w) bad = bad + 1;
                    end
            end
            if (bad != 0) begin errors = errors + 1; $display("FAIL %0s: text / outline pixels changed (%0d)", what, bad); end
            else $display("ok   %0s: the text and the outline of both fields stand in their own rows", what);
        end
    endtask

    integer gf = 0, pair = 0, wtot0, np;
    integer tx_a = 0, tx_b = 0, ol_a = -1, ol_b = -1, t2_a = -1, t2_b = -1;     // text / outline / text beside the pointer of the next pair (reset by do_pair)
    // one pair: the first field parity pa, the second the other; bxa / bxb the sprite positions
    task do_pair(input integer pa, input integer bxa, input integer bxb, output integer ga, output integer gb);
        begin
            wb_idx = pair % 3; wtot0 = wtot;
            for (i = 0; i < 540; i = i + 1) wrow[wb_idx * 540 + i] = 0;
            ga = gf; par[ga] = pa; bxs[ga] = bxa; txs[ga] = tx_a; ols[ga] = ol_a; t2s[ga] = t2_a; gf = gf + 1;
            field(1'b1, pa[0], ga); settle;
            gb = gf; par[gb] = 1 - pa; bxs[gb] = bxb; txs[gb] = tx_b; ols[gb] = ol_b; t2s[gb] = t2_b; gf = gf + 1;
            field(1'b1, 1 - pa, gb); settle;
            pair = pair + 1; tx_a = 0; tx_b = 0; ol_a = -1; ol_b = -1; t2_a = -1; t2_b = -1;
        end
    endtask
    task no_corr(input [8*40-1:0] what);       // no correction word: every row once, nothing more
        begin
            if (wtot - wtot0 != 2 * NL * WPR) begin errors = errors + 1; $display("FAIL %0s: %0d words written, want %0d (no correction word)", what, wtot - wtot0, 2 * NL * WPR); end
        end
    endtask
    task some_corr(input [8*40-1:0] what);
        begin
            if (wtot - wtot0 <= 2 * NL * WPR) begin errors = errors + 1; $display("FAIL %0s: no correction word was written", what); end
        end
    endtask

    // S20 (D13): the one-pixel text beside the pointer, in the pointer's block and not under it, stands untouched in its own rows, in both fields
    task check_t2(input integer bn, input integer ga, input integer gb, input [8*40-1:0] what);
        integer y, pb, bad, f, g, x; reg [31:0] w;
        begin
            pb = par[gb]; bad = 0;
            for (f = 0; f < 2; f = f + 1) begin
                g = f ? gb : ga; x = t2s[g];
                for (y = Y0; y < Y0 + 8; y = y + 1) begin
                    w = pxs(g, y, x);
                    if (pm[(bn * 540 + 2 * y + (f ? pb : 1 - pb)) * 720 + x] !== w) bad = bad + 1;
                end
            end
            if (bad != 0) begin errors = errors + 1; $display("FAIL %0s: the text beside the pointer is damaged (%0d of 16 pixels, at x %0d and %0d)", what, bad, t2s[ga], t2s[gb]); end
            else $display("ok   %0s: the text beside the pointer (x %0d in A, x %0d in B, the pointer's block) stands untouched, 16 of 16 pixels", what, t2s[ga], t2s[gb]);
        end
    endtask
    // S21 (D12): setting Weave off - one field alone: each line to rows 2 y and 2 y + 1 of a buffer of its own, a frame done per field
    integer nfd = 0;
    reg fdone_d = 1'b0;
    always @(posedge clk) begin fdone_d <= fdone; if (fdone != fdone_d) nfd = nfd + 1; end
    task solo(input integer pa, input integer bx, input [8*40-1:0] what);
        integer g, rr, y, p, bad, wbad, nrow, n0; reg [31:0] e;
        begin
            wb_idx = pair % 3; wtot0 = wtot; n0 = nfd;
            for (i = 0; i < 540; i = i + 1) wrow[wb_idx * 540 + i] = 0;
            g = gf; par[g] = pa; bxs[g] = bx; txs[g] = 1; ols[g] = -1; t2s[g] = -1; gf = gf + 1;
            field(1'b1, pa[0], g); settle; pair = pair + 1;
            bad = 0; wbad = 0; nrow = 0;
            for (rr = 0; rr < 2 * NL; rr = rr + 1) begin
                if (wrow[wb_idx * 540 + rr] != WPR) wbad = wbad + 1;
                if (selrow(rr)) begin
                    nrow = nrow + 1;
                    for (p = 0; p < NPX; p = p + 1) if (pm[(wb_idx * 540 + rr) * 720 + p] !== pxs(g, rr / 2, p)) bad = bad + 1;
                end
            end
            if (bad != 0 || wbad != 0 || wtot - wtot0 != 2 * NL * WPR || nfd - n0 != 1) begin
                errors = errors + 1;
                $display("FAIL %0s: %0d pixels differ, %0d rows not written once, %0d words (want %0d), %0d frames done (want 1)", what, bad, wbad, wtot - wtot0, 2 * NL * WPR, nfd - n0);
            end else $display("ok   %0s: %0d rows x %0d pixels = the field's lines doubled, in a buffer of its own, every row once, one frame done", what, nrow, NPX);
        end
    endtask
    integer ga, gb, ps, n, xx;
    initial begin
        for (i = 0; i < 128; i = i + 1) begin par[i] = 0; bxs[i] = -1; txs[i] = 0; ols[i] = -1; t2s[i] = -1; end
        repeat (100) @(posedge clk);
        for (ps = 0; ps < 2; ps = ps + 1) begin      // ps = 0: the pairs start with the even field (second field odd, rows 2 k + 1); ps = 1: they start with the odd one
            if (ps == 1) begin                            // one field without interlace: the next interlaced field opens a pair whatever its parity
                par[gf] = 0; bxs[gf] = -1; txs[gf] = 0; ols[gf] = -1; t2s[gf] = -1; wb_idx = pair % 3; field(1'b0, 1'b0, gf); gf = gf + 1; settle; pair = pair + 1;
            end
            // S10: the same pair three times, no sprite: the plain weave from the first pair on
            for (n = 0; n < 3; n = n + 1) begin
                do_pair(ps, -1, -1, ga, gb);
                $display("run %0d S10 pair %0d: %0d words written", ps, n + 1, wtot - wtot0);
                check_pair(wb_idx, ga, gb, 1, 1, "S10 still pair, plain weave");
                no_corr("S10");
            end
            // S11: the sprite at a new x in every field (16 x 8, 3 blocks a step), three pairs
            for (n = 0; n < 3; n = n + 1) begin
                do_pair(ps, 16 * ((1 + 6 * n) % (NBLK - 1) + 1) , 16 * ((1 + 6 * n + 3) % (NBLK - 1) + 1), ga, gb);
                check_pair(wb_idx, ga, gb, 0, 0, "S11 moving sprite, model");
                check_blocks(wb_idx, ga, gb, "S11 moving sprite");
                some_corr("S11");
            end
            // S12: the sprite stands still: it is shown, so its blocks stay interpolated (the model), the rest is the plain weave; then it is gone: the plain weave
            xx = bxs[gb];
            do_pair(ps, xx, xx, ga, gb); check_pair(wb_idx, ga, gb, 0, 0, "S12 sprite stopped, model");
            check_blocks(wb_idx, ga, gb, "S12 sprite stopped");
            do_pair(ps, xx, xx, ga, gb); check_pair(wb_idx, ga, gb, 0, 0, "S12 sprite still there, model");
            some_corr("S12 stopped");
            do_pair(ps, -1, -1, ga, gb); check_pair(wb_idx, ga, gb, 0, 0, "S12 sprite gone, model");
            check_pair(wb_idx, ga, gb, 1, 1, "S12 sprite gone, plain weave");
            no_corr("S12 gone");
            // S17 a: one-pixel text in one field only (the first, then the second): nothing is corrected
            tx_a = 1; do_pair(ps, -1, -1, ga, gb); check_pair(wb_idx, ga, gb, 1, 1, "S17 text in the first field only, plain"); check_marks(wb_idx, ga, gb, "S17 text A"); no_corr("S17 text A");
            tx_b = 1; do_pair(ps, -1, -1, ga, gb); check_pair(wb_idx, ga, gb, 1, 1, "S17 text in the second field only, plain"); check_marks(wb_idx, ga, gb, "S17 text B"); no_corr("S17 text B");
            // S17 b: a drag outline at a new place in every field (no sprite): the plain weave, the outline is not corrected
            for (n = 0; n < 3; n = n + 1) begin
                ol_a = 16 * ((5 * n) % (NBLK - 3)); ol_b = 16 * ((5 * n + 7) % (NBLK - 3)); tx_a = 1; tx_b = 1;
                do_pair(ps, -1, -1, ga, gb);
                check_pair(wb_idx, ga, gb, 1, 1, "S17 moving outline, plain"); check_marks(wb_idx, ga, gb, "S17 outline"); no_corr("S17 outline");
            end
            // S17 c: the sprite 16 pixels a field at an x that is no multiple of 16, the outline and the text in the picture too: the model, no remnant at A's place
            for (n = 0; n < 3; n = n + 1) begin
                ol_a = 16 * ((5 * n + 2) % (NBLK - 3)); ol_b = 16 * ((5 * n + 9) % (NBLK - 3)); tx_a = 1; tx_b = 1;
                do_pair(ps, 16 * (2 + 2 * n) + 5, 16 * (3 + 2 * n) + 5, ga, gb);
                check_pair(wb_idx, ga, gb, 0, 0, "S17 sprite + outline + text, model");
                check_blocks(wb_idx, ga, gb, "S17 sprite 16 px a field");
                check_marks(wb_idx, ga, gb, "S17 marks with a sprite");
                some_corr("S17 sprite");
            end
            // S17 d: the sprite stops (the same place in both fields), then goes
            xx = bxs[gb];
            ol_a = 32; ol_b = 64; do_pair(ps, xx, xx, ga, gb); check_pair(wb_idx, ga, gb, 0, 0, "S17 sprite stopped, model"); check_blocks(wb_idx, ga, gb, "S17 sprite stopped");
            do_pair(ps, -1, -1, ga, gb); check_pair(wb_idx, ga, gb, 1, 1, "S17 sprite gone, plain"); no_corr("S17 gone");
            // S20 (D13): one-pixel text beside the pointer, in the pointer's 16-pixel block and not under it, in both fields, the pointer moving 16 pixels a field
            for (n = 0; n < 3; n = n + 1) begin
                tx_a = 1; tx_b = 1;
                t2_a = 16 * (2 + 2 * n) + 2; t2_b = 16 * (3 + 2 * n) + 2;
                do_pair(ps, 16 * (2 + 2 * n) + 5, 16 * (3 + 2 * n) + 5, ga, gb);
                check_pair(wb_idx, ga, gb, 0, 0, "S20 text beside the pointer, model");
                check_t2(wb_idx, ga, gb, "S20");
                check_blocks(wb_idx, ga, gb, "S20 pointer");
                some_corr("S20");
            end
`ifndef OLD
            // S21 (D12): lace_cfg b1 = 0 (Weave): the same moving pointer, the plain weave of D1, no correction word
            mfix = 1'b0;
            for (n = 0; n < 3; n = n + 1) begin
                tx_a = 1; tx_b = 1; t2_a = 16 * (2 + 2 * n) + 2; t2_b = 16 * (3 + 2 * n) + 2;
                do_pair(ps, 16 * (2 + 2 * n) + 5, 16 * (3 + 2 * n) + 5, ga, gb);
                check_pair(wb_idx, ga, gb, 1, 1, "S21 Weave, moving pointer, plain");
                no_corr("S21 Weave");
            end
            mfix = 1'b1;
            // S21 (D12): lace_cfg b0 = 0 (Off): interlaced fields alone, each line doubled into a buffer of its own
            weave = 1'b0;
            solo(ps, 16 * 4 + 5, "S21 Off, first field");
            solo(1 - ps, 16 * 5 + 5, "S21 Off, second field");
            weave = 1'b1;
            // the first field after the weave comes back opens a pair again
            do_pair(ps, -1, -1, ga, gb); check_pair(wb_idx, ga, gb, 1, 1, "S21 Weave back on, plain");
            no_corr("S21 back");
`endif
        end
        if (overruns != 16'd0) begin errors = errors + 1; $display("FAIL overruns %0d", overruns); end
        if (errors == 0) $display("PASS tb_madi errors=0");
        else $display("FAIL tb_madi errors=%0d", errors);
        $finish;
    end
endmodule
