// T370 bench: Frame follow of host/hdmi_timing.v at full size (Verilator). A model of the core gives its frame ends (jitter, PAL, a cleared LOF, interlace, NTSC, a doubled mode, a pause
// as for the menu); a model of the application shows a frame 0.3 .. 6 ms after its end at the next output frame. Checked on every output frame: the number of lines is the row's (but in the
// long frame of a jump), its lines differ by at most one pixel, sync pulse, back porch and active area are the row's; and per phase, once locked: the frame's length holds within a
// few pixels, no core frame is shown twice or not at all. A followed row's sync pulse begins at cx 4 (where the data island's preamble begins) and its front porch is 8 pixels or more.
// The steps: a phase without a long frame of its own (longs 0) is checked from its first frame on, the settling included: no line longer or shorter by more than one pixel than in the frame
// before, the frame's length by at most 1/8 pixel a line, by at most 2 pixels a line within 16 frames. The runs from 6 on: 313 to 312 lines and back, missing and late events, disturbed frames,
// the core standing and coming back with the worst phase.
// T390: the vertical sync changes only at the pixel where the sync pulse starts, once a frame, from the line after the front porch, and lasts 5 lines, in the long frame and in every other.
// The longer lines: with a PAL core of 313 lines, once settled, they all lie in the vertical blanking (vb: checked from this output frame on; the phase, taken by the long frame to 1/64 of a frame, comes
// in by 1/256 of what is left a frame, and at 1080p and 720p that adds more than a few pixels to a frame until about 1300 frames after it). The last of them is printed for every phase. The model's event comes up to 20 us late, at
// random; at 1080p that alone moves the number of longer lines by more than the blanking has left, so that row's vb run has a jitter of 2 us (the core's own is the time the end of a frame waits for the DDR2).
// One line per phase; PASS at the end.
#include "Vhdmi_timing.h"
#include "verilated.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
static int fails;
static void bad(const char *w, double got, double want) { if (fails++ < 20) printf("FAIL %s: %g, want %g\n", w, got, want); }
struct Phase { const char *name; double lines_a, lines_b, line_ck; int frames, settle; bool in; bool still; int longs; int once; int kind; int vb; double jit; };   // the core's fields in Amiga lines, taking turns; its line in 28 MHz ticks; output frames, those before the checks (all of them: no check of the rate); followed; the core stands; long frames it may make; every frame shown once from this output frame on (-1: from settle on); what disturbs it (enum Kind); from this output frame on the longer lines are in the vertical blanking (0: not checked); the event's jitter in s (0: 20 us)
enum Kind { NONE, MISSING, LATE, BURST, DISTURBED, WORST };   // one event in 32 does not come; three events 0.5 ms late; 20 frames of 312 lines; six frames of other lengths; the first event at the worst phase
struct Run { int row; int fol; int vfp, vtot, hs, hbp, hact, vact, gear; double pix; Phase ph[7]; };
static double rnd() { return rand() / (RAND_MAX + 1.0); }
static const double TICK = 50e6 * 56.75 / 90 * 0.9;                 // the 28 MHz ticks a second
static void run(const Run &r)
{
    Vhdmi_timing d;
    auto clk = [&] { d.clk = 0; d.eval(); d.clk = 1; d.eval(); };
    d.mode = r.row; d.fol = r.fol; d.align = 0; d.rst = 1; d.core_tgl = 0;
    for (int i = 0; i < 20; i++) clk();
    d.rst = 0;
    const double clkhz = r.pix * r.gear;
    double now = 0, ev = 5000, evj = 5000; long core = 0, shown = 0, avail_n = 0; bool fa = false;
    double avail_t = 0; long pend = 0;
    int pcy = -1; bool php = false, pde = false; long x = 0, lmin = 1 << 30, lmax = 0, flen = 0; int lines = 0, act = 0, hsw = 0, bp = 0, dew = 0, fp = 0, at = -1, fpmin = 1 << 30; bool pvs = false; int vsl = 0, vsn = 0, li_max = 0; long vsall = 0;     // the vertical sync: before, its lines, its pulses in this frame; the last of the longest lines
    bool started = false;
    unsigned jumps = 0;
    long pmin = 0, pmax = 0, prev = 0, hist[16] = {0}; int seen = 0;     // the line and the length of the frame before, of the last 16; whole frames since the last long one
    double tnom = 0;                                                    // the core's frame in clocks
    for (const Phase &p : r.ph) {
        if (!p.name) break;
        long rep = 0, drop = 0, lo = 1L << 40, hi = 0, n = 0; double sum = 0; int changed = 0; long last = 0, biggest = 0, lstep = 0, fstep = 0, slope = 0, lastrep = -1, vblast = -1, rateat = -1, phat = -1, k = 0; const unsigned jumps0 = jumps;
        const int once = p.once < 0 ? p.settle : p.once;
        if (!p.still) tnom = (p.lines_a + p.lines_b) / 2 * p.line_ck / TICK * clkhz;
        if (!p.still && ev < now) { ev = now + (p.kind == WORST ? 0.85 * tnom : 1000); evj = ev; }
        while (n < p.frames) {
            if (!p.still && now >= evj) {
                if (!(p.kind == MISSING && k % 32 == 20)) d.core_tgl = !d.core_tgl;
                core++; k++;
                avail_n = core; avail_t = now + (0.0003 + 0.0057 * rnd()) * clkhz;
                fa = !fa; 
                double li = fa ? p.lines_a : p.lines_b;
                static const double odd[6] = { 100, 313, 40, 400, 313, 200 };
                if (p.kind == BURST && k >= 40 && k < 60) li = 312;
                if (p.kind == DISTURBED && k >= 40 && k < 46) li = odd[k - 40];
                ev += li * p.line_ck / TICK * clkhz; evj = ev + rnd() * (p.jit ? p.jit : 20e-6) * clkhz;
                if (p.kind == LATE && k % 40 < 3) evj += 0.0005 * clkhz;
            }
            if (avail_n && now >= avail_t) { pend = avail_n; avail_n = 0; }
            const bool ce = d.ce;                                   // the pixel registers change at this edge
            clk(); now++;
            if (!ce || !d.running) continue;
            if (d.cx == 0) {                                        // a line has started: the one before is whole
                if (started && x) {
                    if (x >= lmax) li_max = pcy;
                    lines++; flen += x; lmin = std::min(lmin, x); lmax = std::max(lmax, x);
                    if (hsw != r.hs) bad("sync pulse", hsw, r.hs);
                    if (dew && (dew != r.hact || bp != r.hbp)) bad("active pixels / back porch", dew * 10000.0 + bp, r.hact * 10000.0 + r.hbp);
                    if (r.fol && (at != 4 || fp < 8)) bad("sync pulse at cx / front porch", at * 10000.0 + fp, 40008);
                    fpmin = std::min(fpmin, fp);
                    if (dew) act++;
                }
                x = 0; hsw = bp = dew = 0;
                if (d.cy == 0 && pcy != 0) {
                    if (started && lines) {
                        const unsigned j = d.fol_st >> 16;
                        n++; sum += flen;
                        if (lines != r.vtot && j == jumps && lines < r.vtot) bad("lines", lines, r.vtot);
                        if (lines > r.vtot) { if (n > p.settle) bad("a long frame after the settling", lines, r.vtot); }
                        if (lmax - lmin > 1) bad("lines of one frame differ by", lmax - lmin, 1);
                        if (act != r.vact) bad("active lines", act, r.vact);
                        if (vsn != 1) bad("vertical sync pulses in a frame", vsn, 1);
                        if (n > std::max(p.settle, p.vb) && lmax > lmin) vblast = std::max(vblast, (long)li_max);
                        if (j != jumps || lines != r.vtot) seen = 0;
                        else {
                            if (seen && (p.longs == 0 || j == jumps0 + p.longs) && p.in) {
                                lstep = std::max(lstep, std::max(labs(lmax - pmax), labs(lmin - pmin))); fstep = std::max(fstep, labs(flen - prev));
                                if (seen >= 16) slope = std::max(slope, labs(flen - hist[n % 16]));
                            }
                            hist[n % 16] = flen; seen++;
                        }
                        pmin = lmin; pmax = lmax; prev = flen;
                        if (p.in && !p.still) {
                            if (fabs(flen * r.gear / tnom - 1) > 100e-6) rateat = n;                 // the rate, the phase correction in it, is not yet there
                            double e = (now - ev) / tnom - 21.0 / 32; e -= floor(e + 0.5);
                            if (fabs(e) > 1.0 / 32) phat = n;
                        }
                        jumps = j;
                        if (last && lines == r.vtot && labs(flen - last) > biggest) biggest = labs(flen - last);
                        if (n > p.settle) { lo = std::min(lo, flen); hi = std::max(hi, flen); changed += flen != last; }
                        last = lines == r.vtot ? flen : 0;
                    }
                    if (started && !p.still && n > 1 && p.in && pend != shown + 1) { lastrep = n; if (n > once) { if (pend == shown) rep++; else if (pend > shown + 1) drop += pend - shown - 1; } }
                    shown = pend;
                    started = true; lines = 0; act = 0; vsn = 0; flen = 0; lmin = 1 << 30; lmax = 0;
                }
                pcy = d.cy;
            }
            const bool hp = d.hs == (r.row == 12 || r.row == 6 ? 0 : 1);
            const bool lead = hp && !hsw, vp = d.vs == (r.row == 12 || r.row == 6 ? 0 : 1);
            if (vp != pvs) {
                if (!lead) bad("the vertical sync changes away from the sync pulse's start, at cx", d.cx, at);
                if (vp) { if (d.cy != r.vfp) bad("the vertical sync starts in line", d.cy, r.vfp); vsl = 1; vsn++; vsall++; }
                else if (vsl != 5) bad("lines of the vertical sync", vsl, 5);
            } else if (vp && lead) vsl++;
            pvs = vp;
            if (lead) { at = d.cx; fp = x; }
            if (hp) hsw++; else if (hsw && !d.de && !dew) bp++;
            if (d.de) dew++;
            x++;
        }
        const unsigned st = d.fol_st;
        if (p.settle >= p.frames) lo = hi = last;                   // no frames behind the settling: the last one is printed
        const double mean = r.pix / ((double)(lo + hi) / 2), want = p.still ? 0 : TICK / (p.line_ck * (p.lines_a + p.lines_b) / 2);
        printf("row %2d %-26s core %7.4f Hz out %7.4f Hz | line %u + 0..1 x %d lines | frame %ld..%ld px, changed in %d of %d, biggest step %ld | shown twice %ld, not shown %ld | long frames so far %u, vic %d | sync at cx %d, shortest front porch %d\n",
               r.row, p.name, want, mean, st & 4095, r.vtot, lo, hi, changed, p.frames - p.settle, biggest, rep, drop, st >> 16, d.vic, at, fpmin); fpmin = 1 << 30;
        printf("       steps: line %ld px, frame %ld px, in 16 frames %ld px | long frames %u | last frame shown twice or left out: %ld, rate within 100 ppm after %ld, phase within 1/32 after %ld\n", lstep, fstep, slope, jumps - jumps0, lastrep, rateat, phat);
        printf("       vertical sync: %ld pulses so far | the last longer line: %ld, vertical blanking %d lines%s\n", vsall, vblast, r.vtot - r.vact, p.vb ? " (checked)" : "");
        if (p.vb && vblast >= r.vtot - r.vact) bad("a longer line is an active one", vblast, r.vtot - r.vact - 1);
        if ((int)(jumps - jumps0) != p.longs) bad("long frames of the phase", jumps - jumps0, p.longs);
        if (lstep > 1) bad("a line's length changes from frame to frame by", lstep, 1);
        if (fstep > r.vtot / 8) bad("the frame's length changes from frame to frame by", fstep, r.vtot / 8);
        if (slope > 2 * r.vtot) bad("the frame's length changes in 16 frames by", slope, 2 * r.vtot);
        if (((st >> 12) & 1) != p.in) bad("line length in use", (st >> 12) & 1, p.in);
        if (p.in && !p.still) {
            if (rep || drop) bad("shown twice / not shown", rep + drop, 0);
            if (p.settle < p.frames && fabs(mean / want - 1) > 20e-6) bad("rate, ppm off", (mean / want - 1) * 1e6, 0);
        }
        if (p.settle < p.frames && hi - lo > (p.in ? 400 : 0)) bad("the frame's length moves by", hi - lo, p.in ? 400 : 0);
    }
}
int main(int argc, char **argv)      // arguments: how many runs, and the first of them (from 0): side by side they take a part of the time
{
    const double P = 227 * 8, N = 227.5 * 8;
    const Run runs[] = {
        { 14, 1, 4, 1125, 44, 148, 1920, 1080, 1, 148264732, { { "PAL 313", 313, 313, P, 1400, 1100, true, false, 1, -1, NONE }, { "LOF cleared 312", 312, 312, P, 1800, 1500, true, false, 0, -1, NONE }, { "interlace 312/313", 312, 313, P, 1600, 1300, true, false, 0, -1, NONE },
              { "menu: core stands", 1, 1, P, 150, 10, true, true, 0, -1, NONE }, { "NTSC 262/263", 262, 263, N, 1800, 1500, true, false, 1, -1, NONE } } },
        { 14, 1, 4, 1125, 44, 148, 1920, 1080, 1, 148264732, { { "NTSC 263", 263, 263, N, 1700, 1500, true, false, 1, -1, NONE }, { "PAL 313", 313, 313, P, 1800, 1500, true, false, 1, -1, NONE }, { "no rate of the row: 70 Hz", 224, 224, N, 500, 300, false, false, 0, -1, NONE } } },
        { 8, 1, 4, 1125, 44, 148, 1920, 1080, 1, 148071211, { { "NTSC 262/263", 262, 263, N, 700, 500, true, false, 1, -1, NONE }, { "PAL on a 60 Hz row", 313, 313, P, 500, 300, false, false, 0, -1, NONE } } },
        { 13, 1, 5, 750, 40, 220, 1280, 720, 2, 74132366, { { "PAL 313", 313, 313, P, 1600, 500, true, false, 1, -1, NONE, 1300 }, { "NTSC 262/263", 262, 263, N, 1100, 900, true, false, 1, -1, NONE } } },
        { 12, 1, 5, 625, 64, 68, 720, 576, 5, 26957478, { { "PAL 313", 313, 313, P, 1000, 800, true, false, 1, -1, NONE, 800 }, { "NTSC on 576p", 262, 263, N, 400, 250, false, false, 0, -1, NONE } } },
        { 2, 0, 4, 1125, 44, 148, 1920, 1080, 1, 148869143, { { "Off", 313, 313, P, 200, 10, false, false, 0, -1, NONE } } },
        { 14, 1, 4, 1125, 44, 148, 1920, 1080, 1, 148264732, { { "PAL 313", 313, 313, P, 600, 500, true, false, 1, -1, NONE }, { "one event of 32 missing", 313, 313, P, 300, 200, true, false, 0, 0, MISSING },
              { "events 0.5 ms late", 313, 313, P, 200, 200, true, false, 0, 0, LATE }, { "20 frames of 312", 313, 313, P, 300, 300, true, false, 0, 0, BURST },
              { "313 -> 312", 312, 312, P, 1200, 1100, true, false, 0, 0, NONE }, { "312 -> 313", 313, 313, P, 1200, 1100, true, false, 0, 0, NONE } } },
        { 14, 1, 4, 1125, 44, 148, 1920, 1080, 1, 148264732, { { "PAL 313", 313, 313, P, 600, 500, true, false, 1, -1, NONE }, { "six disturbed frames", 313, 313, P, 900, 900, true, false, 0, 500, DISTURBED },
              { "core stands", 1, 1, P, 100, 10, true, true, 0, -1, NONE }, { "comes back, worst phase", 313, 313, P, 1700, 1600, true, false, 0, 500, WORST } } },
        { 14, 1, 4, 1125, 44, 148, 1920, 1080, 1, 148264732, { { "PAL 313, jitter 2 us", 313, 313, P, 1600, 1300, true, false, 1, -1, NONE, 1300, 2e-6 } } },
    };
    int left = argc > 1 ? atoi(argv[1]) : 100, skip = argc > 2 ? atoi(argv[2]) : 0;
    setvbuf(stdout, 0, _IOLBF, 0);
    for (const Run &r : runs) if (skip-- <= 0 && left-- > 0) run(r);
    printf(fails ? "FAIL hdmi_timing follow: %d\n" : "PASS hdmi_timing follow\n", fails);
    return fails != 0;
}
