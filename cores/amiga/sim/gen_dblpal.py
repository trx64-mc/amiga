#!/usr/bin/env python3
"""T344: a DBLPAL test picture, 640 x 432 in 4 colours, all our own (no Kickstart, no Workbench file).
  gen_dblpal.py adf OUT.adf    a bootable disk: the boot block loads the picture, takes the machine and sets the mode
  gen_dblpal.py rom OUT.hex    the same code as the test ROM of run_l2.sh (MODE=dblpal)
  gen_dblpal.py png OUT.png    the picture as it has to look
The mode: 122 colour clocks a line, 573 lines, progressive, 50 Hz, a pixel is one 28 MHz tick (BPLCON0 SHRES), as AmigaVision's 31 kHz launcher (640 x 432)."""
import struct
import sys

W, H, V0, H0 = 640, 432, 44, 73
PLANE = W // 8 * H
COLOURS = [0x013, 0xFFF, 0xF80, 0x0CF]


def picture():
    from PIL import Image, ImageDraw, ImageFont
    m = Image.new("P", (W, H), 0)
    pal = []
    for c in COLOURS:
        pal += [(c >> 8) * 17, (c >> 4 & 15) * 17, (c & 15) * 17]
    m.putpalette(pal + [0] * (768 - len(pal)))
    d = ImageDraw.Draw(m)
    f = ImageFont.load_default()

    def text(x, y, s, k, c):
        l, t, r, b = d.textbbox((0, 0), s, font=f)
        g = Image.new("1", (int(r) + 2, int(b) + 2), 0)
        ImageDraw.Draw(g).text((0, 0), s, font=f, fill=1)
        g = g.resize((g.width * k, g.height * k), 0)
        m.paste(c, (x, y), g)
        return g.width
    for x in range(0, W, 40):
        d.line((x, 0, x, H), fill=3)
    for y in range(0, H, 36):
        d.line((0, y, W, y), fill=3)
    d.rectangle((0, 0, W - 1, H - 1), outline=1)
    d.rectangle((2, 2, W - 3, H - 3), outline=2)
    d.ellipse((W // 2 - 190, H // 2 - 190, W // 2 + 190, H // 2 + 190), outline=1)
    for x, y, s in ((8, 6, "TOP LEFT"), (W - 72, 6, "TOP RIGHT"), (8, H - 20, "BOTTOM LEFT"), (W - 92, H - 20, "BOTTOM RIGHT")):
        d.rectangle((x - 2, y - 1, x + 84 if x > 9 else x + 80, y + 13), fill=0)
        text(x, y, s, 1, 1)
    d.rectangle((150, 96, 490, 182), fill=0, outline=2)
    text(166, 100, "DBLPAL 640 x 432", 3, 1)
    text(166, 148, "small text: every letter must be easy to read", 1, 2)
    d.rectangle((150, 230, 490, 330), fill=0, outline=2)
    for x in range(160, 310, 2):
        d.line((x, 240, x, 300), fill=1)
    for y in range(240, 301, 2):
        d.line((330, y, 480, y), fill=1)
    text(160, 308, "150 dots, every second one", 1, 1)
    text(330, 308, "every second line", 1, 1)
    return m


def planes():
    px = picture().tobytes()
    out = [bytearray(PLANE), bytearray(PLANE)]
    for i, v in enumerate(px):
        for p in (0, 1):
            if v >> p & 1:
                out[p][i >> 3] |= 0x80 >> (i & 7)
    return bytes(out[0] + out[1])


# the copper list lies behind the planes; the bitplane pointers (the words at PATCH) are filled in when the address is known
COPPER = [(0x0E0, 0), (0x0E2, 0), (0x0E4, 0), (0x0E6, 0), (0x1FC, 0), (0x08E, V0 << 8 | H0), (0x090, ((V0 + H) & 0xFF) << 8 | (H0 + W // 4)), (0x1E4, ((V0 + H) >> 8) << 8),
          (0x092, (H0 - 5) // 2), (0x094, (H0 - 5) // 2 + W // 8 - 8), (0x102, 0), (0x104, 0x24), (0x106, 0x0C00), (0x10C, 0x0011), (0x108, 0), (0x10A, 0)] + \
         [(0x180 + 2 * i, c) for i, c in enumerate(COLOURS)] + [(0x100, 0x2241), (0xFFFF, 0xFFFE)]
DATA = PLANE * 2 + len(COPPER) * 4


class Asm:
    def __init__(self):
        self.b = bytearray()

    def w(self, *v):
        for x in v:
            self.b += struct.pack(">H", x & 0xFFFF)

    def l(self, v):
        self.b += struct.pack(">I", v & 0xFFFFFFFF)


def takeover(a):
    """a4 = the data in chip RAM. Everything off, the pointers into the copper list, the beam counter, DMA on, for ever."""
    def custom(reg, v):
        a.w(0x357C, v, reg)                              # move.w #v,reg(a2)
    a.w(0x45F9); a.l(0xDFF000)                           # lea $dff000,a2
    custom(0x09A, 0x7FFF); custom(0x096, 0x7FFF); custom(0x09C, 0x7FFF)
    a.w(0x47F9); a.l(PLANE * 2); a.w(0xD7CC)             # lea PLANE*2,a3 ; adda.l a4,a3        the copper list
    a.w(0x200C)                                          # move.l a4,d0
    for p in (0, 1):
        a.w(0x3740, 8 * p + 6, 0x4840, 0x3740, 8 * p + 2, 0x4840)     # low word ; swap ; high word ; swap
        a.w(0x0680); a.l(PLANE)                          # addi.l #PLANE,d0
    for reg, v in ((0x1C0, 0x79), (0x1C4, 5), (0x1C6, 0x19), (0x1C2, 0x12), (0x1DE, 8), (0x1C8, 572), (0x1CC, 0), (0x1CE, 30), (0x1E0, 3), (0x1CA, 6), (0x1E2, 0x50), (0x1DC, 0x1BA0)):
        custom(reg, v)
    a.w(0x254B, 0x080)                                   # move.l a3,$80(a2)
    custom(0x088, 0)
    custom(0x096, 0x8380)
    a.w(0x60FE)                                          # bra.s *


def data():
    d = planes()
    for r, v in COPPER:
        d += struct.pack(">HH", r, v)
    return d


def adf(path):
    a = Asm()
    a.w(0x2A49)                                          # move.l a1,a5          the trackdisk request
    a.w(0x203C); a.l((DATA + 511) // 512 * 512); a.w(0x223C); a.l(0x10002)    # move.l #whole sectors,d0 ; move.l #MEMF_CHIP|MEMF_CLEAR,d1
    a.w(0x4EAE, -198)                                    # jsr AllocMem(a6)
    a.w(0x4A80, 0x6700); hole = len(a.b); a.w(0)         # tst.l d0 ; beq.w fail
    a.w(0x2840)                                          # move.l d0,a4
    a.w(0x224D)                                          # move.l a5,a1
    a.w(0x337C, 2, 28)                                   # io_Command = CMD_READ
    a.w(0x237C); a.l((DATA + 511) // 512 * 512); a.w(36)
    a.w(0x234C, 40)                                      # io_Data = a4
    a.w(0x237C); a.l(1024); a.w(44)                      # io_Offset
    a.w(0x4EAE, -456)                                    # jsr DoIO(a6)
    a.w(0x224D, 0x337C, 9, 28, 0x42A9, 36, 0x4EAE, -456)  # TD_MOTOR, length 0: off
    a.w(0x4EAE, -132)                                    # jsr Forbid(a6)
    takeover(a)
    struct.pack_into(">H", a.b, hole, len(a.b) - hole)
    a.w(0x70FF, 0x4E75)                                  # fail: moveq #-1,d0 ; rts
    boot = bytearray(b"DOS\0" + bytes(4) + struct.pack(">I", 880) + a.b)
    boot += bytes(1024 - len(boot))
    s = 0
    for i in range(0, 1024, 4):
        s += struct.unpack_from(">I", boot, i)[0]
        if s > 0xFFFFFFFF:
            s = (s & 0xFFFFFFFF) + 1
    struct.pack_into(">I", boot, 4, ~s & 0xFFFFFFFF)
    d = bytes(boot) + data()
    open(path, "wb").write(d + bytes(901120 - len(d)))


def rom(path):
    a = Asm()
    a.l(0x1000); a.l(0xF80008)
    a.w(0x33FC, 0x7FFF); a.l(0xDFF09A)
    a.w(0x13FC, 3); a.l(0xBFE201)
    a.w(0x13FC, 2); a.l(0xBFE001)                        # chip RAM at 0
    a.w(0x207C); a.l(0xF80400); a.w(0x287C); a.l(0x40000); a.w(0x224C)      # a0 = the data in the ROM, a4 = a1 = chip RAM
    a.w(0x203C); a.l((DATA + 3) // 4)                    # move.l #n,d0
    a.w(0x22D8, 0x5380, 0x66FA)                          # move.l (a0)+,(a1)+ ; subq.l #1,d0 ; bne.s
    takeover(a)
    r = bytes(a.b) + bytes(0x400 - len(a.b)) + data()
    r += bytes(0x80000 - len(r))
    open(path, "w").write("".join("%02x%02x\n" % (r[i], r[i + 1]) for i in range(0, len(r), 2)))


def check(path):
    """The frame buffer's picture (720 x 540) against ours: where it lies and how many pixels differ."""
    raw = open(path, "rb").read()
    raw = raw[len(raw) - 720 * 540 * 3:]
    want = planes()
    col = [bytes(((c >> 8) * 17, (c >> 4 & 15) * 17, (c & 15) * 17)) for c in COLOURS]
    rows = [b"".join(col[(want[y * 80 + (x >> 3)] >> (7 - (x & 7)) & 1) | (want[PLANE + y * 80 + (x >> 3)] >> (7 - (x & 7)) & 1) << 1] for x in range(W)) for y in range(H)]
    best = None
    for y0 in range(40, 69):
        for x0 in range(20, 61):
            bad = sum(raw[((y0 + y) * 720 + x0) * 3:][:W * 3] != rows[y] for y in (0, 5, 101, 250, 431))
            if best is None or bad < best[0]:
                best = (bad, x0, y0)
    _, x0, y0 = best
    bad = sum(raw[((y0 + y) * 720 + x0 + x) * 3:][:3] != rows[y][x * 3:x * 3 + 3] for y in range(H) for x in range(W))
    print("%s dblpal picture: at column %d, row %d of 720 x 540, %d of %d pixels differ" % ("PASS" if bad == 0 else "FAIL", x0, y0, bad, W * H))
    return bad != 0


if __name__ == "__main__":
    if sys.argv[1] == "check":
        sys.exit(check(sys.argv[2]))
    elif sys.argv[1] == "png":
        picture().save(sys.argv[2])
    else:
        {"adf": adf, "rom": rom}[sys.argv[1]](sys.argv[2])
