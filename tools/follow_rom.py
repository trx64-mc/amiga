#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""T370: the program of Frame follow's little processor in host/hdmi_timing.v, assembled into that file between its two "follow_rom" lines.

    tools/follow_rom.py build    write it
    tools/follow_rom.py check    the file holds what this program assembles to

One 28 bit accumulator, 32 registers, a word every three clocks. Words of 18 bits: 1 rrrrr iiiiiiiiiiii = STI r, i; else 0 rrrrr ooo xxxxxxxxx, o = LD ADD SUB ST OUT J;
ST x: 0 the accumulator, 1 the pixel count, 2 half the accumulator; J: r = the condition, x = the target; OUT x = the line.
"""
import os
import re
import sys

HOST = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "host")
FILE = os.path.join(HOST, "hdmi_timing.v")
HS_AT, HFP_MIN = 4, 8                    # as in hdmi_timing.v
OPS = ["LD", "ADD", "SUB", "ST", "OUT", "J"]
COND = ["", "neg", "pos", "ev", "fs", "padw", "comm", "off"]      # always; the accumulator's sign; a core event; a frame has started; the repeated line; a result waits and this is the last line; not followed
OUT = ["clr_ev", "clr_fs", "hlen", "ext", "rm1", "inf", "r60", "ready", "pad", "nj", "hit", "cm", "dead", "known"]   # inf, r60, cm, dead: the sign

PROGRAM = """
; ---- start: V lines, HT the table's line, HC the line in cx are set by the row's four words, then here
init:   STI ONE 1 | STI TWO 2 | STI ZERO 0
        LD ZERO | SUB ONE | ST M1 | ST T | ST TC | ST RK | ST FC | OUT rm1 | OUT dead
        LD ZERO | OUT inf | OUT r60 | OUT cm | OUT nj | ST J | ST DP | STI D 3
        LD V | ST A | ADD A | ST A | ADD A | ST A | ADD A | ST A | ADD A | ST A | ADD A | ST A | ADD A | ST V64
        LD HT | OUT hlen | J off halt | SUB HC | OUT ext | OUT ready
idle:   J ev event | J fs frame | J comm commit | J padw padw | J idle
halt:   J halt
; ---- a frame of the core has ended. DP: the length of the one before; one that differs from it by more than 1/64 (a missing or a late event, a program that moves the beam) starts the window again.
; It uses A, B and PH only: Q, X, INF and PJ of the frame before may still wait for the commit. N: 0 .. 15 the window runs. T: the frame's length, the mean of 16; negative: not known. TC: a new length seen, CNT times again
event:  STS E | OUT clr_ev | LD ZERO | ST D | OUT dead
        LD E | SUB PE | ST B | LD E | ST PE
        LD B | SUB DP | ST PH | J pos v1 | LD ZERO | SUB PH
v1:     ST PH | LD B | ST DP | HALF A | HALF A | HALF A | HALF A | HALF A | HALF A | SUB PH | J neg restart
        STI A 16 | LD N | ADD ONE | ST N | SUB A | J neg idle
        LD E | SUB W | HALF A | HALF A | HALF A | HALF A | ST B
        LD E | ST W | LD ZERO | ST N
        LD T | J neg first
        LD B | SUB T | ST PH | J pos e1 | LD ZERO | SUB PH
e1:     SUB V | SUB ONE | J pos far
        LD PH | HALF A | HALF A | HALF A | ADD T | ST T | LD M1 | ST TC | J idle
far:    LD B | SUB TC | ST PH | J pos e2 | LD ZERO | SUB PH
e2:     SUB V | SUB ONE | J neg again
        LD B | ST TC | LD ZERO | ST CNT | J idle
; the same new length again: up to 1/32 away is the same standard and is taken now, the frame glides there; more is another standard, taken after four windows with a long frame
again:  LD CNT | ADD ONE | ST CNT
        LD B | SUB T | ST PH | J pos t1 | LD ZERO | SUB PH
t1:     ST PH | LD T | HALF A | HALF A | HALF A | HALF A | HALF A | SUB PH | J neg other
        LD ONE | J take
other:  LD CNT | SUB TWO | SUB ONE | J neg idle | LD TWO | J take
first:  LD TWO | OUT known
take:   ST RK | LD B | ST T | LD M1 | ST TC | J idle
restart: LD E | ST W | LD ZERO | ST N | J idle
; ---- an output frame has started. D: frames since the core's last event; two or more: the core stands, the last geometry stays
frame:  STS PH | OUT clr_fs
        LD D | ADD ONE | ST D | LD TWO | SUB D | OUT dead | LD D | SUB TWO | J pos idle
        LD T | J neg idle
        LD M1 | ST PJ
        LD FC | ADD ONE | ST FC | J pos calc | LD RK | J neg slew
; every 16 frames, or a new rate at once: 21/32 of a frame is the set point SP, 1/256 of the error is spread over each of the next frames, at most two pixels a line. TGT: the length wanted
calc:   STI A 16 | LD ZERO | SUB A | ST FC
        LD T | HALF X | HALF A | HALF B | HALF A | HALF A | ADD B | ADD X | ST SP
        LD PH | SUB E | SUB SP | ST PH | ADD X | J pos c1 | LD PH | ADD T | ST PH
c1:     LD PH | HALF A | HALF A | HALF A | HALF A | HALF A | HALF A | HALF A | HALF PH
        LD V | ADD V | ST X | SUB PH | J pos c2 | LD X | ST PH
c2:     LD PH | ADD X | J pos c3 | LD ZERO | SUB X | ST PH
c3:     LD T | SUB PH | ST TGT
; a long frame: the first rate known, or another standard. SL: its repeated line ends that long after the core's event, in a window of WL
        LD RK | SUB TWO | J neg slew
        LD ZERO | ST PJ | LD TGT | ST CUR
        LD T | HALF A | HALF A | HALF A | HALF A | HALF A | HALF WL | HALF A | ADD SP | ST SL
; every frame: CUR, the length in use, goes towards TGT by at most 1/8 pixel a line, so no line changes by more than one pixel from a frame to the next
slew:   LD V | HALF A | HALF A | HALF A
        LD TGT | SUB CUR | J neg down
        SUB A | J neg there | LD CUR | ADD A | J put
down:   ADD A | J pos there | LD CUR | SUB A | J put
there:  LD TGT
put:    ST CUR | ST X | LD ZERO | ST Q
; the line Q = frame / lines, X lines of it are a pixel longer
d1:     LD X | SUB V64 | J neg d2 | ST X | STI A 64 | LD Q | ADD A | ST Q | J d1
d2:     LD X | SUB V | J neg d3 | ST X | LD Q | ADD ONE | ST Q | J d2
d3:     STI A 4 | LD Q | SUB HC | SUB A | J neg bad
        LD HT | HALF A | HALF A | HALF A | HALF A | ADD HT | SUB Q | J neg bad
        LD M1 | ST INF
wait:   LD M1 | ST RK | OUT cm | J idle
bad:    LD HT | ST Q | LD ZERO | ST X | ST INF | LD M1 | ST PJ | J wait
; ---- in the last line of the frame: the next frame's line
commit: LD ZERO | OUT cm
        LD Q | OUT hlen | SUB HC | OUT ext | LD X | SUB ONE | OUT rm1 | LD INF | OUT inf
        LD HT | HALF A | HALF A | HALF A | HALF B | HALF A | ADD B | ADD Q | SUB HT | OUT r60
        LD PJ | J neg idle | OUT pad | LD J | ADD ONE | ST J | OUT nj | J idle
; ---- the repeated line of a long frame
padw:   STS A | LD A | SUB E | SUB SL | J neg idle | SUB WL | J neg hit | SUB T | J neg idle
hit:    OUT hit | J idle
"""


def rows():
    t = open(os.path.join(HOST, "hdmi_modes_amiga.vh")).read()
    for m, body in re.findall(r"4'd(\d+): hm_row = \{(.*?)\};", t):
        _, _, hact, hfp, hs, hbp, _, vact, vfp, vs, vbp, _ = [int(x.split("d")[-1].split("b")[-1]) for x in body.split(",")]
        yield int(m), vact + vfp + vs + vbp, hact + hfp + hs + hbp, HS_AT + hs + hbp + hact


def assemble():
    code, label, regs = [], {}, {}

    def reg(n):
        return regs.setdefault(n, len(regs))

    for n in ("V", "HT", "HC"):
        reg(n)
    for line in PROGRAM.splitlines():
        line = line.split(";")[0]
        m = re.match(r"\s*(\w+):", line)
        if m:
            label[m[1]] = len(code)
            line = line[m.end():]
        for ins in line.split("|"):
            f = ins.split()
            if not f:
                continue
            if f[0] == "STI":
                code.append((1 << 17 | reg(f[1]) << 12 | int(f[2]), None, ins))
            elif f[0] == "HALF":                                 # half the accumulator into the register and back
                code.append((reg(f[1]) << 12 | 3 << 9 | 2, None, "ST " + f[1] + ", half"))
                code.append((reg(f[1]) << 12 | 0 << 9, None, "LD " + f[1]))
            elif f[0] == "STS":
                code.append((reg(f[1]) << 12 | 3 << 9 | 1, None, ins))
            elif f[0] == "OUT":
                code.append((4 << 9 | OUT.index(f[1]), None, ins))
            elif f[0] == "J":
                code.append((COND.index(f[1] if len(f) > 2 else "") << 12 | 5 << 9, f[-1], ins))
            else:
                code.append((reg(f[1]) << 12 | OPS.index(f[0]) << 9, None, ins))
    if len(regs) > 32 or len(code) > 448:
        sys.exit("follow_rom: %d registers, %d words" % (len(regs), len(code)))
    out = [(i, w | (label[t] if t else 0), s) for i, (w, t, s) in enumerate(code)]
    for m, v, ht, hc in rows():
        for k, (w, s) in enumerate(((1 << 17 | reg("V") << 12 | v, "row %d: STI V %d" % (m, v)), (1 << 17 | reg("HT") << 12 | ht, "STI HT %d" % ht), (1 << 17 | reg("HC") << 12 | hc, "STI HC %d" % hc),
                                    (5 << 9 | label["init"], "J init"))):
            out.append((448 + 4 * m + k, w, s))
    return out, len(code), len(regs)


def text():
    out, n, r = assemble()
    lines = ["    // ---- follow_rom: made by tools/follow_rom.py build from the program there (%d words, %d registers) - do not edit" % (n, r), "    always @(posedge clk) case (pc)"]
    for i in range(0, len(out), 6):
        lines.append("    " + " ".join("9'd%d: w <= 18'h%05X;" % (a, w) for a, w, _ in out[i:i + 6]))
    return "\n".join(lines + ["    default: w <= 18'h%05X;" % (5 << 9), "    endcase", "    // ---- follow_rom end"]) + "\n"


def main(a):
    t = open(FILE).read()
    b, e = t.index("    // ---- follow_rom: "), t.index("    // ---- follow_rom end\n") + len("    // ---- follow_rom end\n")
    if a == ["build"]:
        open(FILE, "w").write(t[:b] + text() + t[e:])
    elif a == ["check"]:
        if t[b:e] != text():
            sys.exit("follow_rom: host/hdmi_timing.v does not hold this program: run tools/follow_rom.py build")
    else:
        sys.exit("usage: tools/follow_rom.py build | check")
    print("follow_rom: PASS (%d words, %d registers)" % assemble()[1:])


main(sys.argv[1:])
