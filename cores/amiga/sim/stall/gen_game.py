#!/usr/bin/env python3
"""The load of the stall bench (tb_stall.sv): a hand-assembled ROM image (hex words, $readmemh) that keeps the machine busy the way a scrolling game does.
Written for this project; no third party code or data. It is a MODEL of such a game: what the chipset fetches and how the CPU works beside it, no picture of any title.
  gen_game.py out.hex aga|ocs  key=value ...
  planes, fmode   the bitplanes (lores, 320 x 256 out of a playfield 80 bytes wide) and FMODE; every frame scrolls one line down and one pixel to the side
  bobs            objects a frame, 48 x 32 pixels, cookie cut (channels A, B, C and D), one blit a plane, started when the one before is done
  loops, iters    the CPU's work of a frame: so many different loops of about 60 instructions, each run iters times; then it waits for the vertical blank
  rnd             words read from a random place of a 64 KB table in a loop's body
  code, data      where the program and its data lie (fast RAM at $200000; slow RAM at $C00000)
Beside that: the copper (pointers, 32 colour changes down the screen), eight sprites of 100 lines, four voices."""
import random, struct, sys
out, chips = sys.argv[1], sys.argv[2]
aga = chips == 'aga'
P = dict(planes=8 if aga else 5, fmode=0, bobs=6 if aga else 10, loops=24, iters=10 if aga else 6, rnd=1, code=0x200000 if aga else 0xC00000, data=0x220000 if aga else 0xC10000)
for kv in sys.argv[3:]:
    k, v = kv.split('='); P[k] = int(v, 0)
R = random.Random(381)
B = 0x40000 if aga else 0x10000
STR = 0x8000
SPR, AUD, GFX, BUF = B + 8 * STR if aga else 0x40000, 0x90000 if aga else 0x48000, 0xA0000 if aga else 0x58000, 0xB0000 if aga else 0x68000
COP = 0x1800
C = 0xDFF000

class Asm:
    def __init__(s, org): s.org, s.c, s.lab, s.fix = org, bytearray(), {}, []
    def w(s, *xs):
        for x in xs: s.c += struct.pack('>H', x & 0xFFFF)
    def l(s, x): s.c += struct.pack('>I', x & 0xFFFFFFFF)
    def here(s): return s.org + len(s.c)
    def label(s, n): s.lab[n] = s.here()
    def rel(s, op, n): s.w(op); s.fix.append((len(s.c), n, 'r')); s.w(0)          # an opcode with a 16 bit distance
    def abs(s, op, n): s.w(op); s.fix.append((len(s.c), n, 'a')); s.l(0)          # an opcode with a 32 bit address
    def mw(s, imm, a): s.w(0x33FC, imm); s.l(a)
    def ml(s, imm, a): s.w(0x23FC); s.l(imm); s.l(a)
    def mb(s, imm, a): s.w(0x13FC, imm & 0xFF); s.l(a)
    def done(s):
        for at, n, k in s.fix:
            t = s.lab[n]
            s.c[at:at + (2 if k == 'r' else 4)] = struct.pack('>H', (t - (s.org + at)) & 0xFFFF) if k == 'r' else struct.pack('>I', t)
        return bytes(s.c)

# ---- the program in RAM. a0 object, a1 table, a2 chip RAM buffer, a4 pointer table, a5 custom chips, a6 blits; d0-d3 values, d4 random index, d5 loop count, d7 blits left
g = Asm(P['code'])
NF = 32
g.label('restart')
g.abs(0x49F9, 'ptrs')                                                  # lea ptrs,a4
g.w(0x243C); g.l(NF)                                                    # move.l #NF,d2
g.w(0x33C2); g.l(0x110)
g.label('frame')
for k in range(P['planes']):                                            # the playfield's place into the copper list
    g.w(0x33DC); g.l(COP + 8 * k + 2)                                    # move.w (a4)+,abs
    g.w(0x33DC); g.l(COP + 8 * k + 6)
g.w(0x33DC); g.l(COP + 8 * P['planes'] + 2)                              # BPLCON1
g.abs(0x4DF9, 'blits')                                                 # lea blits,a6
g.w(0x3E3C, P['bobs'] * P['planes'])                                    # move.w #n,d7
g.w(0x247C); g.l(BUF)                                                   # movea.l #BUF,a2
for n in range(P['loops']):
    g.w(0x207C); g.l(P['data'] + R.randrange(0, 0x30000 if aga else 0x20000, 64))          # movea.l #object,a0
    g.w(0x227C); g.l(P['data'] + (0x40000 if aga else 0x28000) + 0x8000)          # movea.l #table,a1
    g.w(0x3A3C, P['iters'] - 1)
    g.label('l%d' % n)
    m = 60
    slots = set(R.sample(range(m), P['rnd']))
    for i in range(m):
        r = R.random(); a, b = R.randrange(4), R.randrange(4); d = R.randrange(0, 96, 2)
        if i in slots:
            g.w(0xD87C, R.randrange(0, 65536, 2) | 2)                     # add.w #x,d4
            g.w(0x0244, 0xFFFE)                                        # andi.w #-2,d4
            g.w(0x3031 | a << 9, 0x4000)                                # move.w (a1,d4.w),da
            g.w(0xB144 | a << 9)                                       # eor.w da,d4
            g.w(0x0244, 0xFFFE)
        elif r < .20: g.w(0x2028 | a << 9, d)                           # move.l d(a0),da
        elif r < .34: g.w(0x3028 | a << 9, d)                           # move.w d(a0),da
        elif r < .42: g.w(0x3140 | a, d)                                # move.w da,d(a0)
        elif r < .45: g.w(0x2140 | a, d)                                # move.l da,d(a0)
        elif r < .47: g.w(0x34C0 | a)                                   # move.w da,(a2)+
        elif r < .50: g.w(0xC0C0 | a << 9 | b)                          # mulu.w db,da
        elif r < .62: g.w(0xD080 | a << 9 | b)                          # add.l db,da
        elif r < .70: g.w(0xB180 | b << 9 | a)                          # eor.l db,da
        elif r < .78: g.w(0xE388 | a)                                   # lsl.l #1,da
        elif r < .86: g.w(0x5280 | a)                                   # addq.l #1,da
        elif r < .94: g.w(0x4A40 | a, 0x6702, 0x5280 | b)                # tst.w da ; beq.s over ; addq.l #1,db
        else: g.w(0x0680 | a); g.l(R.getrandbits(32))                   # addi.l #x,da
    g.w(0x41E8, 36)                                                    # lea 36(a0),a0
    g.rel(0x6100, 'blit')                                              # bsr blit
    g.w(0x51CD, (g.lab['l%d' % n] - (g.here() + 2)) & 0xFFFF)               # dbra d5,loop
g.w(0x52B9); g.l(0x100)                                                 # addq.l #1,$100: a frame's work is done
g.label('wait')
g.rel(0x6100, 'blit')
g.w(0x302D, 0x001E, 0x0800, 5)                                          # move.w INTREQR(a5),d0 ; btst #5,d0
g.rel(0x6700, 'wait')
g.w(0x3B7C, 0x0020, 0x009C)                                              # INTREQ: the vertical blank is taken
g.w(0x5379); g.l(0x110)                                                 # subq.w #1,$110
g.rel(0x6700, 'restart')
g.rel(0x6000, 'frame')
g.label('blit')
g.w(0x4A47); g.rel(0x6700, 'bout')
g.w(0x082D, 6, 0x0002); g.rel(0x6600, 'bout')                            # btst #6,DMACONR(a5): the blitter is busy
g.w(0x5347)
g.w(0x2B5E, 0x50, 0x2B5E, 0x4C, 0x2B56, 0x48, 0x2B5E, 0x54)                # BLTAPT, BLTBPT, BLTCPT = BLTDPT
g.w(0x3B7C, 32 << 6 | 4, 0x58)                                            # BLTSIZE: 4 words x 32 lines
g.label('bout'); g.w(0x4E75)
g.label('ptrs')
for f in range(NF):
    for k in range(P['planes']):
        p = B + k * STR + 80 * (2 * f) + 2 * (f >> 4)
        g.w(p >> 16, p & 0xFFFF)
    g.w((15 - (f & 15)) * 0x11)
g.label('blits')
for b in range(P['bobs']):
    at = R.randrange(20, 200) * 80 + R.randrange(0, 34, 2); src = GFX + R.randrange(8) * 0x1000
    for k in range(P['planes']):
        g.l(src); g.l(src + 0x100 + k * 0x100); g.l(B + k * STR + at)
ram = g.done()

# ---- the start in the ROM
r = Asm(0xF80000)
r.l(0x1000); r.l(0xF80008)
r.mw(0x7FFF, C + 0x9A); r.mw(0x7FFF, C + 0x96); r.mb(3, 0xBFE201); r.mb(2, 0xBFE001)
if P['code'] >> 20 in (2, 3, 4, 5): r.mw(0x2000, 0xE80048)                   # autoconfig: the fast RAM's first card
r.abs(0x41F9, 'image'); r.w(0x227C); r.l(P['code']); r.w(0x303C, (len(ram) + 3) // 4 - 1)
r.w(0x22D8, 0x51C8, 0xFFFC)                                               # move.l (a0)+,(a1)+ ; dbra
cop = []
for k in range(P['planes']): cop += [(0xE0 + 4 * k, 0), (0xE2 + 4 * k, 0)]
cop += [(0x102, 0), (0x100, 0x0200 | (P['planes'] & 7) << 12 | (0x10 if P['planes'] > 7 else 0)), (0x104, 0x24)]
mod = 80 - 40 - (8 if P['fmode'] & 3 == 3 else 2)
cop += [(0x108, mod), (0x10A, mod), (0x8E, 0x2C81), (0x90, 0x2CC1), (0x92, 0x30 if P['fmode'] & 3 == 0 else 0x18), (0x94, 0xD0)]
if aga: cop += [(0x1FC, P['fmode']), (0x106, 0)]
for s in range(8): cop += [(0x120 + 4 * s, (SPR + 0x400 * s) >> 16), (0x122 + 4 * s, (SPR + 0x400 * s) & 0xFFFF)]
for y in range(32): cop += [((0x2C + 6 * y) << 8 | 7, 0xFFFE), (0x180, y * 0x81 & 0xFFF)]
cop += [(0xFFFF, 0xFFFE)]
a = COP
for x, y in cop: r.mw(x, a); r.mw(y, a + 2); a += 4
for s in range(8):
    v0 = 0x40 + 8 * s
    r.mw(v0 << 8 | 0x48 + 12 * s, SPR + 0x400 * s); r.mw((v0 + 100) << 8, SPR + 0x400 * s + 2)
    r.ml(0, SPR + 0x400 * s + 4 + 400)
r.ml(0, 0x100)
r.ml(COP, C + 0x80); r.mw(0, C + 0x88)
for v in range(4):
    r.ml(AUD + 0x2000 * v, C + 0xA0 + 16 * v); r.mw(0x1000, C + 0xA4 + 16 * v); r.mw(160 + 23 * v, C + 0xA6 + 16 * v); r.mw(48, C + 0xA8 + 16 * v)
r.mw(0x0FCA, C + 0x40); r.mw(0, C + 0x42); r.ml(0xFFFFFFFF, C + 0x44)              # BLTCON0/1: D = A B + /A C; the word masks
r.mw(72, C + 0x60); r.mw(0, C + 0x62); r.mw(0, C + 0x64); r.mw(72, C + 0x66)          # modulos C, B, A, D
r.mw(0x83EF, C + 0x96)                                                     # DMA: bitplanes, copper, blitter, sprites, sound
r.w(0x2A7C); r.l(C)                                                       # movea.l #custom,a5
r.w(0x4EF9); r.l(P['code'])
r.label('image'); r.c += ram + b'\0' * 4
rom = bytearray(524288); img = r.done(); rom[:len(img)] = img
open(out, 'w').write(''.join('%04x\n' % (rom[i] << 8 | rom[i + 1]) for i in range(0, len(rom), 2)))
print('program %d bytes at %06x' % (len(ram), P['code']), P)
