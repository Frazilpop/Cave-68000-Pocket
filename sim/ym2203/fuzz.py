#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Cave 68000 for Analogue Pocket: random YM2203 register logs, in
# tools/mame_cave_z80.lua's format, for sim/ym2203's tb_ym2203 – every part
# of the chip played, where the two games' music plays only what it uses:
# random voices on the three FM channels (every algorithm, feedback, DT1,
# MUL, KS, every rate and level, SSG-EG in all its shapes), channel 3's own
# F-numbers switched on and off, F-numbers changed under held notes, keys
# turned on and off, one operator or several at a time; and the SSG's tones,
# noise, envelope shapes and periods, fixed levels and the mixer.
# The timers are left alone (the reference has none; the play logs check them
# against MAME's status reads). The prescaler is set to 3 as the games set it
# (2D, then 2E), or with --pre6 left at 6.
#
#   python3 -I sim/ym2203/fuzz.py <out.txt> [--seed N] [--seconds S]
import argparse
import random

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("--seed", type=int, default=1)
ap.add_argument("--seconds", type=float, default=20.0)
ap.add_argument("--pre6", action="store_true")
args = ap.parse_args()
rnd = random.Random(args.seed)

Z80 = 8_000_000
out = []
tick = Z80 // 100          # start at 10 ms


def w(reg, val):
    """An address write and a data write, the data write 20-40 us after the last."""
    global tick
    out.append("%.12f Z W 40 %02x" % (tick / Z80, reg))
    tick += 11 + rnd.randrange(8)
    out.append("%.12f Z W 41 %02x" % (tick / Z80, val & 0xff))
    tick += 160 + rnd.randrange(160)


def fnum(base):
    w(base + 4, rnd.randrange(64))
    if rnd.random() < 0.05:        # the latch is one for the three channels
        w(0xa4 | (base & 8) | rnd.randrange(3), rnd.randrange(64))
    w(base, rnd.randrange(256))


def voice(ch):
    w(0xb0 + ch, rnd.randrange(64))
    fnum(0xa0 + ch)
    for op in range(4):
        s = ch + 4 * op
        w(0x30 + s, rnd.randrange(128))
        w(0x40 + s, rnd.choice((rnd.randrange(128), rnd.randrange(40))))
        w(0x50 + s, (rnd.randrange(4) << 6) | rnd.randrange(32))
        w(0x60 + s, rnd.randrange(32))
        w(0x70 + s, rnd.randrange(32))
        w(0x80 + s, rnd.randrange(256))
        w(0x90 + s, rnd.randrange(16) if rnd.random() < 0.4 else 0)


def ssg():
    r = rnd.random()
    if r < 0.4:
        ch = rnd.randrange(3)
        w(2 * ch, rnd.randrange(256))
        w(2 * ch + 1, rnd.choice((0, 0, 1, rnd.randrange(16))))
    elif r < 0.55:
        w(6, rnd.randrange(32))
    elif r < 0.7:
        w(7, rnd.randrange(256))
    elif r < 0.85:
        w(8 + rnd.randrange(3), rnd.randrange(32))
    elif r < 0.95:
        w(0x0b, rnd.randrange(256))
        w(0x0c, rnd.choice((0, 0, 1, rnd.randrange(16))))
        w(0x0d, rnd.randrange(16))
    else:
        w(0x0e + rnd.randrange(2), rnd.randrange(256))


if not args.pre6:
    for reg in (0x2d, 0x2e):
        out.append("%.12f Z W 40 %02x" % (tick / Z80, reg))
        tick += 72
for ch in range(3):
    voice(ch)
end = int(args.seconds * Z80)
while tick < end:
    r = rnd.random()
    if r < 0.40:
        w(0x28, (rnd.randrange(16) << 4) | rnd.randrange(4))
    elif r < 0.52:
        fnum(0xa0 + rnd.randrange(3))
    elif r < 0.58:
        fnum(0xa8 + rnd.randrange(3))
    elif r < 0.62:
        w(0x27, rnd.choice((0x00, 0x40, 0xc0)))
    elif r < 0.72:
        voice(rnd.randrange(3))
    elif r < 0.82:
        w(rnd.randrange(3, 10) << 4 | rnd.randrange(16), rnd.randrange(256))
    else:
        for _ in range(rnd.randrange(1, 5)):
            ssg()
    tick += rnd.randrange(Z80 // 60)
open(args.out, "w").write("# fuzz %d\n" % args.seed + "\n".join(out) + "\n")
