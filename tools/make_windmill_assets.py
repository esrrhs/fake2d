#!/usr/bin/env python3
"""Generate original sunlit pastoral pixel-art assets and looping BGM for WINDMILL TRAIL.

Deterministic generator: run from repo root (or pass --root) to regenerate:
  - assets/w_tiles.png                 (256x64, 8x2 grid of 32x32 tiles)
  - assets/art/windmill_hero.png       (440x96, 11 frames x 2 forms, 40x48 cells)
  - assets/art/windmill_enemies.png    (144x108, 4 frames x 3 enemies, 36x36 cells)
  - assets/art/windmill_props.png      (192x32, 6 props, 32x32 cells)
  - assets/art/windmill_tower.png      (160x240, Grand Windmill Tower)
  - assets/art/windmill_sails.png      (160x160, rotating lattice sails)
  - assets/art/windmill_sky.png        (640x360, parallax layer 0: sky + sun + clouds)
  - assets/art/windmill_hills_far.png  (640x220, parallax layer 1: distant terraced hills & mills)
  - assets/art/windmill_groves_mid.png (640x200, parallax layer 2: olive groves & stone aqueducts)
  - assets/art/windmill_fg.png         (640x120, parallax layer 3: foreground meadow & wildflowers)
  - assets/art/windmill_cover.png      (512x288, launcher cover art)
  - assets/windmill_bgm.wav            (22050 Hz 16-bit mono original pastoral looping BGM)
"""
from __future__ import annotations

import argparse
import math
import random
import struct
import wave
from pathlib import Path
from PIL import Image, ImageDraw

# ---------------------------------------------------------------------------
# Color helpers
# ---------------------------------------------------------------------------
def lerp_c(a, b, t):
    t = max(0.0, min(1.0, t))
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(len(a)))


def put_rect(draw, x, y, w, h, col):
    if w > 0 and h > 0:
        draw.rectangle([x, y, x + w - 1, y + h - 1], fill=col)


# ---------------------------------------------------------------------------
# 1. Tileset: assets/w_tiles.png (256x64, 8x2 of 32x32)
# ---------------------------------------------------------------------------
def make_tileset(out_path: Path):
    T = 32
    img = Image.new("RGBA", (8 * T, 2 * T), (0, 0, 0, 0))
    px = img.load()
    rng = random.Random(4201)

    def tile_xy(tid):
        return (tid % 8) * T, (tid // 8) * T

    def setp(tid, x, y, col):
        if 0 <= x < T and 0 <= y < T:
            ox, oy = tile_xy(tid)
            px[ox + x, oy + y] = col

    # 0: Meadow grass top + warm valley earth
    for y in range(T):
        for x in range(T):
            n = ((x * 13 + y * 29) ^ (x * 7)) & 7
            if y < 6 + (x * 3 % 3 == 0):
                if y == 0:
                    col = (158, 224, 102, 255)
                elif y < 4:
                    col = (104, 186, 74, 255) if n > 2 else (124, 202, 86, 255)
                else:
                    col = (64, 134, 54, 255)
            elif y == 7 + (x * 3 % 3 == 0):
                col = (98, 62, 38, 255)
            else:
                base = (156, 108, 68, 255)
                if (x + y * 3) % 11 == 0:
                    base = (176, 128, 84, 255)
                elif (x * 5 + y * 2) % 13 == 0:
                    base = (128, 84, 50, 255)
                col = base
            setp(0, x, y, col)
    # tiny meadow pebbles & flowers on grass
    for fx, fc in [(6, (255, 244, 160, 255)), (21, (255, 210, 220, 255))]:
        setp(0, fx, 1, fc)
        setp(0, fx + 1, 2, fc)

    # 1: Deep valley earth with warm stones
    for y in range(T):
        for x in range(T):
            base = (146, 98, 60, 255)
            if (x * 7 + y * 11) % 17 == 0:
                base = (168, 120, 78, 255)
            elif (x * 3 + y * 13) % 19 == 0:
                base = (118, 76, 46, 255)
            elif (x % 16 in (3, 4, 5)) and (y % 16 in (6, 7)):
                base = (132, 118, 102, 255)
            setp(1, x, y, base)

    # 2: Timber Crate (fragile banded wooden crate)
    for y in range(T):
        for x in range(T):
            border = x < 3 or x >= T - 3 or y < 3 or y >= T - 3
            diag = abs(x - y) <= 2 or abs((T - 1 - x) - y) <= 2
            if x == 0 or y == 0 or x == T - 1 or y == T - 1:
                col = (94, 54, 28, 255)
            elif border:
                col = (182, 122, 66, 255) if (x < 3 or y < 3) else (138, 86, 44, 255)
            elif diag and 4 <= x <= T - 5 and 4 <= y <= T - 5:
                col = (164, 108, 56, 255)
            else:
                plank = 12 if (y % 7 == 0) else 0
                col = (198 - plank, 144 - plank, 84 - plank, 255)
            setp(2, x, y, col)
    # corner brass rivets
    for rx, ry in [(3, 3), (T - 5, 3), (3, T - 5), (T - 5, T - 5)]:
        for dy in range(2):
            for dx in range(2):
                setp(2, rx + dx, ry + dy, (238, 204, 104, 255))

    # 3: Rune Chest (carved golden-trimmed chest with glowing teal-gold wind rune)
    for y in range(T):
        for x in range(T):
            if x == 0 or y == 0 or x == T - 1 or y == T - 1:
                col = (88, 54, 24, 255)
            elif x <= 2 or y <= 2 or x >= T - 3 or y >= T - 3:
                col = (242, 196, 76, 255) if (x <= 2 or y <= 2) else (196, 140, 44, 255)
            elif x == 3 or y == 3 or x == T - 4 or y == T - 4:
                col = (120, 74, 34, 255)
            else:
                col = (176, 114, 54, 255) if y < 14 else (154, 96, 44, 255)
            setp(3, x, y, col)
    # wind swirl rune in center
    rune_pts = [
        (15, 8), (16, 8), (17, 9), (18, 10), (18, 12), (17, 13), (15, 14),
        (13, 14), (12, 13), (12, 11), (13, 10), (15, 10), (16, 11),
        (11, 18), (13, 18), (15, 18), (17, 18), (19, 18), (20, 17),
        (13, 22), (15, 22), (17, 22), (18, 21),
    ]
    for rx, ry in rune_pts:
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                if abs(dx) + abs(dy) <= 1:
                    setp(3, rx + dx, ry + dy, (110, 232, 226, 255))
    for rx, ry in rune_pts:
        setp(3, rx, ry, (255, 250, 190, 255))

    # 4: Spent Chest (opened bronze-riveted wooden block)
    for y in range(T):
        for x in range(T):
            if x == 0 or y == 0 or x == T - 1 or y == T - 1:
                col = (72, 54, 40, 255)
            elif x <= 2 or y <= 2 or x >= T - 3 or y >= T - 3:
                col = (146, 118, 86, 255)
            else:
                col = (122, 92, 66, 255) if (y % 6 != 0) else (106, 78, 56, 255)
            setp(4, x, y, col)
    for rx, ry in [(4, 4), (T - 6, 4), (4, T - 6), (T - 6, T - 6)]:
        setp(4, rx, ry, (186, 162, 128, 255))

    # 5: Mossy Stone Block (valley limestone with moss trim)
    for y in range(T):
        for x in range(T):
            if x == 0 or y == 0 or x == T - 1 or y == T - 1:
                col = (84, 92, 82, 255)
            elif y < 4 and (x * 5 % 7 != 0):
                col = (108, 174, 78, 255) if y < 2 else (78, 136, 58, 255)
            elif y == 16 or (y < 16 and x == 16) or (y > 16 and x == 8):
                col = (104, 112, 102, 255)
            else:
                hi = 18 if (x < 4 or y < 6) else 0
                grit = ((x * 11 + y * 7) % 13 == 0) * 12
                col = (166 + hi - grit, 172 + hi - grit, 158 + hi - grit, 255)
            setp(5, x, y, col)

    # 6: One-way Timber Bridge (top 11px slatted wood deck + side ropes)
    for y in range(12):
        for x in range(T):
            if y == 0:
                col = (94, 56, 28, 255)
            elif y < 7:
                gap = (x % 8 == 0)
                col = (110, 68, 36, 255) if gap else (206, 148, 86, 255)
                if y == 1 and not gap:
                    col = (232, 180, 114, 255)
            elif y < 10:
                col = (132, 84, 44, 255)
            else:
                col = (88, 52, 26, 255)
            setp(6, x, y, col)

    # 7: Oak Water-Barrel Top (replaces green pipe cap!)
    for y in range(T):
        for x in range(T):
            if x < 2 or x >= T - 2:
                continue
            if y == 0 or y == T - 1 or x == 2 or x == T - 3:
                col = (76, 46, 24, 255)
            elif 6 <= y <= 9 or 22 <= y <= 25:
                # iron/brass hoop
                shade = abs(x - 15) * 4
                col = (min(255, 210 - shade), min(255, 178 - shade), min(255, 112 - shade), 255)
            else:
                stave = 14 if (x % 6 == 0) else 0
                lit = max(0, 26 - abs(x - 11) * 3)
                col = (min(255, 168 + lit - stave), min(255, 112 + lit - stave), min(255, 62 + lit - stave), 255)
            setp(7, x, y, col)

    # 8: Oak Water-Barrel Body
    for y in range(T):
        for x in range(T):
            if x < 4 or x >= T - 4:
                continue
            if x == 4 or x == T - 5:
                col = (76, 46, 24, 255)
            elif 12 <= y <= 15:
                shade = abs(x - 15) * 4
                col = (min(255, 198 - shade), min(255, 168 - shade), min(255, 108 - shade), 255)
            else:
                stave = 14 if (x % 6 == 0) else 0
                lit = max(0, 22 - abs(x - 11) * 3)
                col = (min(255, 158 + lit - stave), min(255, 104 + lit - stave), min(255, 56 + lit - stave), 255)
            setp(8, x, y, col)

    # 9: Glowing Wind Emblem (pinwheel coin collectible)
    cx, cy = 16, 16
    for y in range(T):
        for x in range(T):
            dx, dy = x - cx, y - cy
            d = math.hypot(dx, dy)
            if d <= 10.5:
                ang = math.atan2(dy, dx)
                blade = math.sin(ang * 4.0 + d * 0.25)
                if d >= 9.0:
                    col = (182, 116, 28, 255)
                elif d <= 3.0:
                    col = (255, 252, 220, 255)
                elif blade > 0:
                    col = (255, 226, 98, 255)
                else:
                    col = (238, 178, 52, 255)
                setp(9, x, y, col)

    # 10: Windmill Tower Cream Wall
    for y in range(T):
        for x in range(T):
            if x < 2 or x >= T - 2 or y < 2 or y >= T - 2:
                col = (134, 88, 50, 255)
            else:
                col = (242, 230, 202, 255) if ((x + y) % 9 != 0) else (230, 216, 188, 255)
            setp(10, x, y, col)

    # 11: Terracotta Roof Tile
    for y in range(T):
        for x in range(T):
            row_band = (y % 8 == 0)
            col = (158, 70, 48, 255) if row_band else (204, 98, 66, 255)
            if (x + (y // 8) * 4) % 8 == 0:
                col = (176, 80, 54, 255)
            setp(11, x, y, col)

    # 12: Arched Mill Door
    for y in range(T):
        for x in range(T):
            if math.hypot(x - 16, max(0, 12 - y)) < 11 or (y >= 12 and 5 <= x <= 26):
                col = (94, 56, 34, 255) if (x % 5 != 0) else (72, 42, 24, 255)
            else:
                col = (238, 226, 198, 255)
            setp(12, x, y, col)

    # 13: Slope Up 45° (grass-capped sunlit valley slope rising left-to-right)
    # 14: Slope Down 45° (falling left-to-right)
    for tid, rising in [(13, True), (14, False)]:
        for x in range(T):
            line = (T - 1 - x) if rising else x
            for y in range(T):
                below = y - line
                if below < 0:
                    continue
                if below == 0:
                    col = (164, 230, 108, 255)
                elif below <= 4:
                    col = (104, 186, 74, 255)
                elif below <= 6:
                    col = (64, 134, 54, 255)
                else:
                    grit = 16 if ((x * 7 + y * 13) % 15 == 0) else 0
                    col = (152 - grit, 104 - grit, 64 - grit, 255)
                setp(tid, x, y, col)

    # 15: Wildflower Meadow Grass Tuft (non-solid decorative)
    for x in range(2, T - 2):
        h = 6 + ((x * 7) % 6)
        for y in range(T - h, T):
            setp(15, x, y, (84, 166, 62, 255) if y > T - h + 2 else (136, 212, 92, 255))
    for fx, fy, fc in [(7, T - 9, (255, 240, 110, 255)), (17, T - 11, (255, 255, 255, 255)),
                       (24, T - 8, (255, 178, 136, 255))]:
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                if abs(dx) + abs(dy) <= 1:
                    setp(15, fx + dx, fy + dy, fc)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    img.save(out_path)


# ---------------------------------------------------------------------------
# 2. Hero Sprite Sheet: Pip, Valley Explorer (440x96 = 11x2 frames of 40x48)
# ---------------------------------------------------------------------------
def make_hero_sheet(out_path: Path):
    CW, CH = 40, 48
    N = 11
    img = Image.new("RGBA", (CW * N, CH * 2), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # Frames: 0=idle0, 1=idle1, 2..5=run0..3, 6=jump_up, 7=jump_fall, 8=skid, 9=hurt, 10=cheer
    for row in range(2):
        powered = (row == 1)
        tunic = (42, 164, 164, 255) if not powered else (46, 188, 178, 255)
        tunic_hi = (88, 206, 198, 255) if not powered else (138, 242, 224, 255)
        tunic_sh = (26, 112, 118, 255)
        scarf = (245, 194, 66, 255) if not powered else (255, 232, 112, 255)
        scarf_sh = (204, 136, 32, 255)
        hat = (196, 152, 92, 255) if not powered else (238, 198, 104, 255)
        hat_sh = (142, 100, 52, 255)
        hat_band = (44, 156, 148, 255) if not powered else (255, 136, 62, 255)
        hair = (104, 68, 42, 255)
        skin = (252, 214, 178, 255)
        skin_sh = (224, 172, 136, 255)
        pants = (96, 76, 60, 255)
        boot = (118, 68, 38, 255)
        outline = (42, 34, 30, 255)

        for f in range(N):
            ox = f * CW
            oy = row * CH

            # Pose offsets
            bob = 0
            lean = 0
            l_leg = (0, 0)
            r_leg = (0, 0)
            arm_f = (0, 0)
            arm_b = (0, 0)
            scarf_dx = -6
            scarf_dy = 0
            cheer = False
            hurt = False

            if f == 0:
                bob = 0
                scarf_dx, scarf_dy = -5, 1
            elif f == 1:
                bob = 1
                scarf_dx, scarf_dy = -7, 0
            elif f == 2:  # run 0
                bob = -1
                lean = 1
                l_leg = (-5, -1)
                r_leg = (5, -2)
                arm_f = (4, -2)
                arm_b = (-4, 1)
                scarf_dx, scarf_dy = -10, -1
            elif f == 3:  # run 1
                bob = 0
                lean = 1
                l_leg = (-1, 0)
                r_leg = (2, -1)
                arm_f = (1, 0)
                arm_b = (-1, 0)
                scarf_dx, scarf_dy = -9, 1
            elif f == 4:  # run 2
                bob = -1
                lean = 1
                l_leg = (5, -2)
                r_leg = (-5, -1)
                arm_f = (-4, 1)
                arm_b = (4, -2)
                scarf_dx, scarf_dy = -11, -2
            elif f == 5:  # run 3
                bob = 0
                lean = 1
                l_leg = (2, -1)
                r_leg = (-1, 0)
                arm_f = (-1, 0)
                arm_b = (1, 0)
                scarf_dx, scarf_dy = -8, 1
            elif f == 6:  # jump rise
                bob = -3
                lean = 1
                l_leg = (-3, -4)
                r_leg = (4, -6)
                arm_f = (5, -6)
                arm_b = (-4, -3)
                scarf_dx, scarf_dy = -9, 4
            elif f == 7:  # jump fall
                bob = -1
                l_leg = (-4, -2)
                r_leg = (4, -2)
                arm_f = (6, -4)
                arm_b = (-6, -4)
                scarf_dx, scarf_dy = -8, -5
            elif f == 8:  # skid / brake
                bob = 1
                lean = -2
                l_leg = (5, 0)
                r_leg = (-4, 0)
                arm_f = (-4, -2)
                arm_b = (4, 1)
                scarf_dx, scarf_dy = -6, -3
            elif f == 9:  # hurt
                bob = -2
                lean = -2
                hurt = True
                l_leg = (-3, -2)
                r_leg = (4, -3)
                arm_f = (5, -5)
                arm_b = (-5, -5)
                scarf_dx, scarf_dy = -7, -3
            elif f == 10:  # victory cheer
                bob = -2
                cheer = True
                l_leg = (-3, 0)
                r_leg = (3, 0)
                arm_f = (4, -10)
                arm_b = (-4, -10)
                scarf_dx, scarf_dy = -9, -3

            cx = ox + 20 + lean
            base_y = oy + 46 + bob

            # Wind-powered subtle golden breeze sparkles behind Pip (no muddy oval)
            if powered:
                sp = (f % 3) - 1
                put_rect(draw, cx - 13, max(oy + 2, base_y - 30 + sp), 2, 2, (255, 246, 168, 220))
                put_rect(draw, cx + 12, max(oy + 2, base_y - 24 - sp), 2, 2, (130, 244, 234, 220))

            # Flowing golden scarf tail (behind body)
            sx = cx - 4
            sy = base_y - 22
            pts = [
                (sx, sy),
                (sx + scarf_dx // 2, sy + scarf_dy - 1),
                (sx + scarf_dx, sy + scarf_dy + 1),
                (sx + scarf_dx - 2, sy + scarf_dy + 5),
                (sx + scarf_dx // 2, sy + scarf_dy + 4),
                (sx, sy + 4),
            ]
            draw.polygon(pts, fill=scarf, outline=outline)

            # Back arm
            bax = cx - 5 + arm_b[0]
            bay = base_y - 20 + arm_b[1]
            put_rect(draw, bax - 2, bay, 5, 8, outline)
            put_rect(draw, bax - 1, bay + 1, 3, 6, tunic_sh)
            put_rect(draw, bax - 1, bay + 6, 3, 3, skin_sh)

            # Legs & boots
            for lx, ly in [(-4 + l_leg[0], l_leg[1]), (2 + r_leg[0], r_leg[1])]:
                px0 = cx + lx
                py0 = base_y - 11 + ly
                put_rect(draw, px0 - 1, py0, 6, 7, outline)
                put_rect(draw, px0, py0 + 1, 4, 5, pants)
                put_rect(draw, px0 - 1, py0 + 6, 7, 5, outline)
                put_rect(draw, px0, py0 + 7, 5, 3, boot)

            # Tunic torso + cream collar + satchel belt
            put_rect(draw, cx - 7, base_y - 24, 14, 15, outline)
            put_rect(draw, cx - 6, base_y - 23, 12, 13, tunic)
            put_rect(draw, cx - 5, base_y - 23, 4, 11, tunic_hi)
            # Cream collar & satchel strap
            put_rect(draw, cx - 4, base_y - 23, 8, 3, (246, 238, 214, 255))
            put_rect(draw, cx - 6, base_y - 14, 12, 2, (124, 78, 42, 255))
            put_rect(draw, cx + 1, base_y - 14, 3, 2, (242, 200, 82, 255))
            # Scarf neck wrap
            put_rect(draw, cx - 6, base_y - 24, 12, 4, scarf)
            put_rect(draw, cx - 6, base_y - 21, 12, 1, scarf_sh)

            # Head (round friendly explorer face)
            hx = cx - 6
            hy = base_y - 36
            put_rect(draw, hx - 1, hy - 1, 14, 13, outline)
            put_rect(draw, hx, hy, 12, 11, skin)
            put_rect(draw, hx, hy + 8, 12, 3, skin_sh)
            # Hair tufts
            put_rect(draw, hx - 1, hy + 1, 4, 6, hair)
            put_rect(draw, hx + 1, hy, 8, 3, hair)
            # Eyes & expression
            if hurt:
                put_rect(draw, hx + 5, hy + 4, 2, 2, outline)
                put_rect(draw, hx + 9, hy + 4, 2, 2, outline)
                put_rect(draw, hx + 6, hy + 8, 4, 2, (180, 74, 64, 255))
            else:
                put_rect(draw, hx + 5, hy + 4, 2, 3, outline)
                put_rect(draw, hx + 9, hy + 4, 2, 3, outline)
                put_rect(draw, hx + 5, hy + 4, 1, 1, (255, 255, 255, 255))
                put_rect(draw, hx + 9, hy + 4, 1, 1, (255, 255, 255, 255))
                if cheer:
                    put_rect(draw, hx + 6, hy + 8, 4, 2, (206, 94, 78, 255))

            # Sunlit straw/canvas explorer hat (wide brim, teal band, feather crest when powered)
            put_rect(draw, cx - 11, hy - 3, 22, 4, outline)
            put_rect(draw, cx - 10, hy - 2, 20, 2, hat)
            put_rect(draw, cx - 7, hy - 8, 14, 6, outline)
            put_rect(draw, cx - 6, hy - 7, 12, 5, hat)
            put_rect(draw, cx - 6, hy - 4, 12, 2, hat_band)
            put_rect(draw, cx - 5, hy - 7, 5, 2, (242, 212, 152, 255))
            if powered:
                # glowing wind feather plume tucked neatly inside the 40x48 cell
                py_top = max(oy + 1, hy - 11)
                draw.polygon([(cx - 3, hy - 6), (cx - 10, py_top), (cx - 1, py_top + 2)],
                             fill=(110, 240, 228, 255), outline=outline)
                put_rect(draw, cx - 7, py_top + 2, 3, 2, (255, 246, 176, 255))

            # Front arm
            fax = cx + 4 + arm_f[0]
            fay = base_y - 21 + arm_f[1]
            put_rect(draw, fax - 2, fay, 5, 8, outline)
            put_rect(draw, fax - 1, fay + 1, 3, 6, tunic)
            put_rect(draw, fax - 1, fay + 6, 3, 3, skin)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    img.save(out_path)


# ---------------------------------------------------------------------------
# 3. 3 Original Animated Enemies (144x108 = 4 frames x 3 rows of 36x36)
# ---------------------------------------------------------------------------
def make_enemies_sheet(out_path: Path):
    CW, CH = 36, 36
    img = Image.new("RGBA", (CW * 4, CH * 3), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    outline = (42, 32, 26, 255)

    # Row 0: Clockwork Beetle (brass-amber mechanical beetle)
    for f in range(4):
        ox, oy = f * CW, 0
        cx, cy = ox + 18, oy + 22
        squished = (f == 3)
        if squished:
            draw.ellipse([cx - 13, cy + 5, cx + 13, cy + 12], fill=(196, 132, 48, 255), outline=outline)
            put_rect(draw, cx - 6, cy + 7, 12, 2, (245, 206, 108, 255))
            continue
        bob = -1 if f == 1 else 0
        # animated brass legs
        leg_off = [-2, 0, 2][f]
        for lx in (-9, -3, 3, 9):
            ly = cy + 8 + ((leg_off if lx < 0 else -leg_off) // 2)
            put_rect(draw, cx + lx - 1, ly, 3, 5, outline)
            put_rect(draw, cx + lx, ly + 1, 1, 3, (164, 118, 62, 255))
        # domed copper/brass carapace
        draw.ellipse([cx - 12, cy - 9 + bob, cx + 12, cy + 10 + bob],
                     fill=(198, 124, 44, 255), outline=outline)
        draw.arc([cx - 10, cy - 7 + bob, cx + 10, cy + 7 + bob], 190, 350,
                 fill=(248, 204, 102, 255), width=2)
        # clockwork winding key on back
        ky = cy - 13 + bob
        put_rect(draw, cx - 1, ky + 2, 3, 5, outline)
        kw = 5 if f != 1 else 3
        draw.ellipse([cx - kw, ky - 2, cx + kw, ky + 3], fill=(242, 212, 118, 255), outline=outline)
        # glowing teal optical lens eyes
        put_rect(draw, cx - 8, cy - 1 + bob, 4, 4, outline)
        put_rect(draw, cx - 7, cy + bob, 2, 2, (112, 242, 234, 255))
        put_rect(draw, cx - 2, cy - 1 + bob, 4, 4, outline)
        put_rect(draw, cx - 1, cy + bob, 2, 2, (112, 242, 234, 255))

    # Row 1: Rolling Bramble (bouncy meadow burr critter)
    for f in range(4):
        ox, oy = f * CW, CH
        cx, cy = ox + 18, oy + 21
        if f == 3:
            draw.ellipse([cx - 13, cy + 6, cx + 13, cy + 13], fill=(78, 134, 58, 255), outline=outline)
            continue
        ang_off = f * 0.65
        # outer meadow leaf spines
        for i in range(8):
            a = ang_off + i * (math.pi * 2 / 8)
            x1 = cx + int(math.cos(a) * 13)
            y1 = cy + int(math.sin(a) * 13)
            x2 = cx + int(math.cos(a + 0.3) * 8)
            y2 = cy + int(math.sin(a + 0.3) * 8)
            x3 = cx + int(math.cos(a - 0.3) * 8)
            y3 = cy + int(math.sin(a - 0.3) * 8)
            draw.polygon([(x1, y1), (x2, y2), (x3, y3)], fill=(116, 178, 72, 255), outline=outline)
        draw.ellipse([cx - 10, cy - 10, cx + 10, cy + 10], fill=(82, 142, 58, 255), outline=outline)
        draw.ellipse([cx - 7, cy - 7, cx + 5, cy + 3], fill=(108, 172, 74, 255))
        # bright berry eyes
        put_rect(draw, cx - 5, cy - 3, 4, 4, (255, 248, 224, 255))
        put_rect(draw, cx - 4, cy - 2, 2, 2, (196, 52, 62, 255))
        put_rect(draw, cx + 1, cy - 3, 4, 4, (255, 248, 224, 255))
        put_rect(draw, cx + 2, cy - 2, 2, 2, (196, 52, 62, 255))

    # Row 2: Breeze Wisp (floating sunlit wind spirit)
    for f in range(4):
        ox, oy = f * CW, CH * 2
        cx, cy = ox + 18, oy + 18
        if f == 3:
            draw.ellipse([cx - 10, cy - 4, cx + 10, cy + 4], fill=(180, 246, 242, 170))
            continue
        bob = [-2, 0, 2][f]
        # swirling wind aura
        draw.ellipse([cx - 13, cy - 11 + bob, cx + 13, cy + 11 + bob],
                     fill=(132, 234, 232, 80), outline=(170, 246, 240, 180))
        # fluttering ribbon tails
        for side in (-1, 1):
            tx = cx + side * 8
            ty = cy + 3 + bob + (2 if f == 1 else 0)
            draw.polygon([(tx, ty - 2), (tx + side * 6, ty + 4), (tx + side * 2, ty + 7)],
                         fill=(255, 228, 118, 220))
        # bright core
        draw.ellipse([cx - 8, cy - 8 + bob, cx + 8, cy + 8 + bob],
                     fill=(238, 252, 250, 255), outline=(66, 168, 176, 255))
        # friendly glowing eyes
        put_rect(draw, cx - 4, cy - 2 + bob, 2, 3, (34, 96, 118, 255))
        put_rect(draw, cx + 2, cy - 2 + bob, 2, 3, (34, 96, 118, 255))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    img.save(out_path)


# ---------------------------------------------------------------------------
# 4. Props Sheet (192x32 = 6 cells of 32x32)
# ---------------------------------------------------------------------------
def make_props_sheet(out_path: Path):
    T = 32
    img = Image.new("RGBA", (T * 6, T), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    outline = (46, 36, 28, 255)

    # 0: Wind Feather power-up
    draw.ellipse([4, 4, 28, 28], fill=(255, 242, 160, 72))
    draw.polygon([(8, 25), (14, 14), (24, 5), (25, 11), (18, 20), (11, 26)],
                 fill=(116, 236, 224, 255), outline=outline)
    draw.line([(8, 26), (23, 7)], fill=(255, 246, 170, 255), width=2)

    # 1: Windvane Checkpoint (inactive)
    ox = T
    put_rect(draw, ox + 14, 8, 4, 23, outline)
    put_rect(draw, ox + 15, 9, 2, 21, (156, 134, 108, 255))
    draw.polygon([(ox + 7, 10), (ox + 25, 10), (ox + 21, 6), (ox + 11, 6)],
                 fill=(178, 166, 142, 255), outline=outline)

    # 2: Windvane Checkpoint (active, glowing golden vane + ribbon)
    ox = T * 2
    draw.ellipse([ox + 6, 2, ox + 26, 20], fill=(255, 236, 128, 86))
    put_rect(draw, ox + 14, 8, 4, 23, outline)
    put_rect(draw, ox + 15, 9, 2, 21, (226, 184, 82, 255))
    draw.polygon([(ox + 6, 10), (ox + 26, 10), (ox + 22, 5), (ox + 10, 5)],
                 fill=(255, 224, 88, 255), outline=outline)
    draw.polygon([(ox + 18, 13), (ox + 29, 15), (ox + 26, 19), (ox + 18, 17)],
                 fill=(76, 212, 164, 255), outline=outline)

    # 3: Large HUD Wind Emblem
    ox = T * 3
    draw.ellipse([ox + 4, 4, ox + 28, 28], fill=(250, 196, 56, 255), outline=(146, 88, 20, 255))
    draw.ellipse([ox + 8, 8, ox + 24, 24], fill=(255, 234, 122, 255))
    draw.polygon([(ox + 16, 6), (ox + 20, 14), (ox + 16, 16), (ox + 12, 14)], fill=(255, 252, 218, 255))
    draw.polygon([(ox + 16, 26), (ox + 20, 18), (ox + 16, 16), (ox + 12, 18)], fill=(238, 168, 42, 255))

    # 4: Wooden Trail Signpost
    ox = T * 4
    put_rect(draw, ox + 14, 14, 4, 17, outline)
    put_rect(draw, ox + 15, 15, 2, 15, (148, 96, 52, 255))
    draw.polygon([(ox + 5, 7), (ox + 24, 7), (ox + 28, 12), (ox + 24, 17), (ox + 5, 17)],
                 fill=(204, 148, 86, 255), outline=outline)
    put_rect(draw, ox + 8, 10, 14, 2, (118, 74, 38, 255))
    put_rect(draw, ox + 8, 13, 10, 2, (118, 74, 38, 255))

    # 5: Sparkle / Dust Puff
    ox = T * 5
    draw.ellipse([ox + 6, 6, ox + 26, 26], fill=(255, 250, 224, 210))
    draw.ellipse([ox + 10, 10, ox + 22, 22], fill=(255, 255, 255, 255))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    img.save(out_path)


# ---------------------------------------------------------------------------
# 5. Grand Windmill Tower (160x240) + Rotating Sails (160x160)
# ---------------------------------------------------------------------------
def make_windmill_tower(tower_path: Path, sails_path: Path):
    W, H = 160, 240
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    outline = (62, 46, 36, 255)

    # Tapered stone base + cream plaster body
    draw.polygon([(36, 238), (124, 238), (112, 86), (48, 86)],
                 fill=(242, 232, 206, 255), outline=outline)
    # Stone masonry lower band
    draw.polygon([(36, 238), (124, 238), (120, 186), (40, 186)],
                 fill=(166, 170, 158, 255), outline=outline)
    for y in range(198, 238, 12):
        draw.line([(40, y), (120, y)], fill=(116, 120, 110, 255), width=1)
    # Timber framing beams
    for y in (118, 154, 186):
        t = (y - 86) / (238 - 86)
        x0 = int(48 - 12 * t)
        x1 = int(112 + 12 * t)
        put_rect(draw, x0, y - 3, x1 - x0, 6, (142, 92, 50, 255))
    # Warm glowing round window
    draw.ellipse([66, 126, 94, 152], fill=(255, 224, 124, 255), outline=outline)
    draw.line([(80, 126), (80, 152)], fill=outline, width=2)
    draw.line([(66, 139), (94, 139)], fill=outline, width=2)
    # Arched wooden doorway at bottom
    draw.pieslice([62, 194, 98, 230], 180, 360, fill=(112, 66, 36, 255), outline=outline)
    put_rect(draw, 62, 212, 36, 26, (112, 66, 36, 255))
    draw.rectangle([62, 212, 98, 238], outline=outline)
    put_rect(draw, 88, 222, 4, 4, (242, 200, 82, 255))
    # Conical terracotta roof + brass spire
    draw.polygon([(38, 88), (122, 88), (80, 26)], fill=(198, 92, 58, 255), outline=outline)
    draw.polygon([(46, 86), (80, 32), (80, 86)], fill=(224, 118, 78, 255))
    put_rect(draw, 78, 12, 4, 16, (238, 198, 82, 255))
    draw.ellipse([74, 8, 86, 18], fill=(255, 228, 112, 255), outline=outline)
    # Sail hub mount
    draw.ellipse([70, 78, 90, 98], fill=(138, 88, 48, 255), outline=outline)
    tower_path.parent.mkdir(parents=True, exist_ok=True)
    img.save(tower_path)

    # Rotating sails (160x160 centered at 80,80)
    S = 160
    sails = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sails)
    c = S // 2
    for arm in range(4):
        ang = arm * math.pi / 2.0
        ca, sa = math.cos(ang), math.sin(ang)
        px_v, py_v = -sa, ca
        # main wooden spar
        x1, y1 = c + int(ca * 74), c + int(sa * 74)
        sd.line([(c, c), (x1, y1)], fill=(116, 72, 36, 255), width=5)
        # cream canvas sail blade on one side of spar
        pts = [
            (c + int(ca * 14), c + int(sa * 14)),
            (c + int(ca * 72), c + int(sa * 72)),
            (c + int(ca * 70 + px_v * 20), c + int(sa * 70 + py_v * 20)),
            (c + int(ca * 18 + px_v * 16), c + int(sa * 18 + py_v * 16)),
        ]
        sd.polygon(pts, fill=(252, 244, 218, 236), outline=(146, 98, 54, 255))
        # wooden lattice ribs
        for d in (28, 42, 56):
            rx0, ry0 = c + int(ca * d), c + int(sa * d)
            rx1, ry1 = c + int(ca * d + px_v * 18), c + int(sa * d + py_v * 18)
            sd.line([(rx0, ry0), (rx1, ry1)], fill=(168, 114, 62, 255), width=2)
    sd.ellipse([c - 9, c - 9, c + 9, c + 9], fill=(238, 194, 78, 255), outline=outline)
    sd.ellipse([c - 4, c - 4, c + 4, c + 4], fill=(255, 244, 178, 255))
    sails.save(sails_path)


# ---------------------------------------------------------------------------
# 6. 4-Layer Parallax Backgrounds
# ---------------------------------------------------------------------------
def make_parallax(art_dir: Path):
    # Layer 0: Sunlit sky + warm sun + fluffy cumulus clouds (640x360)
    W, H = 640, 360
    sky = Image.new("RGBA", (W, H), (0, 0, 0, 255))
    spx = sky.load()
    top_c = (78, 162, 232, 255)
    mid_c = (146, 210, 246, 255)
    bot_c = (248, 236, 196, 255)
    for y in range(H):
        t = y / (H - 1)
        col = lerp_c(top_c, mid_c, t * 1.45) if t < 0.68 else lerp_c(mid_c, bot_c, (t - 0.68) / 0.32)
        for x in range(W):
            spx[x, y] = col
    # Warm sunlit orb (properly alpha-composited)
    for r, a in [(68, 36), (46, 72), (30, 140), (20, 255)]:
        layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        ImageDraw.Draw(layer).ellipse([510 - r, 76 - r, 510 + r, 76 + r], fill=(255, 248, 202, a))
        sky = Image.alpha_composite(sky, layer)
    # Painted cumulus clouds (tile seamlessly horizontally, alpha-composited)
    cloud_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    cd = ImageDraw.Draw(cloud_layer)
    clouds = [(80, 74, 1.0), (260, 56, 1.2), (430, 96, 0.9), (600, 72, 1.0)]
    for cx, cy, sc in clouds:
        for dx, dy, rx, ry in [(-28, 6, 26, 14), (0, -4, 34, 20), (30, 6, 24, 14), (6, 10, 36, 12)]:
            for wrap in (-W, 0, W):
                cd.ellipse([cx + wrap + int(dx * sc) - int(rx * sc), cy + int(dy * sc) - int(ry * sc),
                            cx + wrap + int(dx * sc) + int(rx * sc), cy + int(dy * sc) + int(ry * sc)],
                           fill=(255, 253, 246, 235))
    sky = Image.alpha_composite(sky, cloud_layer)
    sky.save(art_dir / "windmill_sky.png")

    # Layer 1: Distant terraced hills with miniature windmill silhouettes (640x220)
    H1 = 220
    hills = Image.new("RGBA", (W, H1), (0, 0, 0, 0))
    hd = ImageDraw.Draw(hills)
    # Far blue-green ridge
    pts_far = [(0, H1)]
    for x in range(0, W + 1, 8):
        y = 92 + int(28 * math.sin(x * 2 * math.pi / W + 0.5) + 14 * math.cos(x * 4 * math.pi / W))
        pts_far.append((x, y))
    pts_far.append((W, H1))
    hd.polygon(pts_far, fill=(134, 186, 162, 255))
    # Warm sunlit pastoral hills
    pts_near = [(0, H1)]
    for x in range(0, W + 1, 8):
        y = 128 + int(24 * math.sin(x * 2 * math.pi / W + 2.1) + 10 * math.sin(x * 6 * math.pi / W))
        pts_near.append((x, y))
    pts_near.append((W, H1))
    hd.polygon(pts_near, fill=(116, 178, 104, 255))
    # Sunlit pasture terrace stripes
    for x in range(0, W, 16):
        y = 138 + int(24 * math.sin(x * 2 * math.pi / W + 2.1))
        hd.line([(x, y), (x + 12, y + 2)], fill=(154, 206, 118, 160), width=2)
    # Distant silhouette windmills on hilltops
    for mx, my in [(152, 116), (488, 112)]:
        hd.polygon([(mx - 7, my + 24), (mx + 7, my + 24), (mx + 4, my), (mx - 4, my)],
                   fill=(98, 148, 92, 255))
        hd.polygon([(mx - 6, my), (mx + 6, my), (mx, my - 9)], fill=(132, 118, 92, 255))
        for ang in (0.4, 1.97, 3.54, 5.11):
            hd.line([(mx, my + 2), (mx + int(math.cos(ang) * 16), my + 2 + int(math.sin(ang) * 16))],
                    fill=(232, 232, 206, 200), width=2)
    hills.save(art_dir / "windmill_hills_far.png")

    # Layer 2: Mid-ground sunlit olive/oak groves & stone aqueduct arches (640x200)
    H2 = 200
    mid = Image.new("RGBA", (W, H2), (0, 0, 0, 0))
    md = ImageDraw.Draw(mid)
    # Stone aqueduct spanning across the valley
    aq_y = 114
    put_rect(md, 0, aq_y, W, 10, (194, 188, 166, 255))
    put_rect(md, 0, aq_y, W, 3, (226, 220, 198, 255))
    for ax in range(0, W, 64):
        put_rect(md, ax, aq_y + 10, 12, H2 - aq_y, (176, 170, 150, 255))
        md.arc([ax + 10, aq_y + 8, ax + 64, aq_y + 52], 180, 360, fill=(166, 160, 142, 255), width=4)
    # Rolling sunlit meadow foreground bank
    pts_m = [(0, H2)]
    for x in range(0, W + 1, 8):
        y = 148 + int(12 * math.sin(x * 4 * math.pi / W + 0.9))
        pts_m.append((x, y))
    pts_m.append((W, H2))
    md.polygon(pts_m, fill=(88, 158, 74, 255))
    # Sunlit olive/oak tree clusters
    for tx, ty, r in [(54, 134, 22), (96, 142, 18), (242, 138, 24), (376, 136, 20), (540, 132, 24), (586, 140, 18)]:
        put_rect(md, tx - 3, ty + 6, 6, 22, (118, 82, 50, 255))
        md.ellipse([tx - r, ty - r, tx + r, ty + r // 2], fill=(74, 144, 64, 255))
        md.ellipse([tx - r + 4, ty - r + 2, tx + r - 6, ty], fill=(116, 186, 86, 255))
    mid.save(art_dir / "windmill_groves_mid.png")

    # Layer 3: Foreground swaying meadow grass & wildflowers (640x120)
    H3 = 120
    fg = Image.new("RGBA", (W, H3), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fg)
    rng = random.Random(99)
    for x in range(0, W, 6):
        bh = rng.randint(16, 36)
        lean = rng.randint(-4, 4)
        fd.polygon([(x, H3), (x + 5, H3), (x + 2 + lean, H3 - bh)],
                   fill=(58, 128, 48, 220))
        if rng.random() < 0.14:
            fc = rng.choice([(255, 244, 126, 240), (255, 255, 255, 240), (255, 196, 142, 240)])
            fd.ellipse([x + lean - 2, H3 - bh - 3, x + lean + 4, H3 - bh + 3], fill=fc)
    fg.save(art_dir / "windmill_fg.png")


# ---------------------------------------------------------------------------
# 7. Launcher Cover Art: assets/art/windmill_cover.png (512x288)
# ---------------------------------------------------------------------------
def make_cover(art_dir: Path, out_path: Path):
    W, H = 512, 288
    sky = Image.open(art_dir / "windmill_sky.png").resize((W, H), Image.Resampling.BILINEAR)
    hills = Image.open(art_dir / "windmill_hills_far.png").resize((W, 180), Image.Resampling.BILINEAR)
    mid = Image.open(art_dir / "windmill_groves_mid.png").resize((W, 160), Image.Resampling.BILINEAR)
    tower = Image.open(art_dir / "windmill_tower.png").resize((120, 180), Image.Resampling.NEAREST)
    sails = Image.open(art_dir / "windmill_sails.png").rotate(22, resample=Image.Resampling.BILINEAR).resize((128, 128), Image.Resampling.BILINEAR)
    hero = Image.open(art_dir / "windmill_hero.png").crop((80, 0, 120, 48)).resize((60, 72), Image.Resampling.NEAREST)

    canvas = sky.copy()
    canvas.alpha_composite(hills, (0, 108))
    canvas.alpha_composite(mid, (0, 128))
    draw = ImageDraw.Draw(canvas)
    # Foreground sunlit hill curve
    pts = [(0, H)]
    for x in range(0, W + 1, 8):
        y = 228 - int(22 * math.sin(x * math.pi / W))
        pts.append((x, y))
    pts.append((W, H))
    draw.polygon(pts, fill=(84, 162, 64, 255))
    # Sunlit dirt path curving toward the windmill
    draw.polygon([(40, H), (145, H), (336, 212), (308, 212)], fill=(214, 166, 104, 255))
    # Composite Grand Windmill Tower & Sails on the sunlit crest
    canvas.alpha_composite(tower, (306, 48))
    canvas.alpha_composite(sails, (302, 46))
    # Composite Pip running along the sunlit trail
    canvas.alpha_composite(hero, (124, 174))
    # Floating dandelion seeds & golden wind streaks (alpha-composited)
    dand = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    dd = ImageDraw.Draw(dand)
    for dx, dy in [(68, 92), (186, 68), (244, 124), (446, 112), (218, 182), (468, 168)]:
        dd.ellipse([dx - 2, dy - 2, dx + 2, dy + 2], fill=(255, 252, 224, 240))
        dd.line([(dx - 16, dy + 2), (dx - 4, dy)], fill=(255, 248, 200, 165), width=1)
    canvas = Image.alpha_composite(canvas, dand)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)


# ---------------------------------------------------------------------------
# 8. Original Pastoral Looping BGM: assets/windmill_bgm.wav (22050 Hz mono)
# ---------------------------------------------------------------------------
def make_bgm(out_path: Path):
    sr = 22050
    bpm = 116.0
    step_sec = 60.0 / bpm / 2.0  # eighth note
    # 100% original sunlit G-major pastoral melody (32 eighth-notes = 4 bars)
    # G4=392, A4=440, B4=493.88, C5=523.25, D5=587.33, E5=659.25, G5=783.99
    melody = [
        392.00, 493.88, 587.33, 659.25, 587.33, 493.88, 440.00, 493.88,
        523.25, 587.33, 659.25, 523.25, 587.33, 0.0,    493.88, 440.00,
        392.00, 493.88, 587.33, 783.99, 659.25, 587.33, 493.88, 587.33,
        523.25, 493.88, 440.00, 493.88, 392.00, 0.0,    440.00, 493.88,
    ]
    bass = [
        196.00, 293.66, 196.00, 293.66, 196.00, 293.66, 146.83, 220.00,
        130.81, 196.00, 130.81, 196.00, 146.83, 220.00, 146.83, 220.00,
        196.00, 293.66, 196.00, 293.66, 164.81, 246.94, 164.81, 246.94,
        130.81, 196.00, 146.83, 220.00, 196.00, 293.66, 196.00, 146.83,
    ]
    total_steps = len(melody)
    n_step = int(round(sr * step_sec))
    samples = []
    for i in range(total_steps):
        mf = melody[i]
        bf = bass[i]
        for k in range(n_step):
            t = k / sr
            u = k / n_step
            env_m = min(1.0, u * 18.0) * math.exp(-u * 2.8)
            env_b = min(1.0, u * 14.0) * math.exp(-u * 2.2)
            # Warm flute/harp hybrid for melody
            val = 0.0
            if mf > 0.0:
                ph = 2.0 * math.pi * mf * t
                val += 0.24 * env_m * (0.72 * math.sin(ph) + 0.20 * math.sin(2 * ph) + 0.08 * math.sin(3 * ph))
            # Soft plucked acoustic bass
            if bf > 0.0:
                phb = 2.0 * math.pi * bf * t
                val += 0.16 * env_b * (0.8 * math.sin(phb) + 0.2 * math.sin(2 * phb))
            val = max(-0.95, min(0.95, val))
            samples.append(int(round(val * 32767.0)))
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(out_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(struct.pack("<" + "h" * len(samples), *samples))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    args = p.parse_args()
    assets = args.root / "assets"
    art = assets / "art"
    make_tileset(assets / "w_tiles.png")
    make_hero_sheet(art / "windmill_hero.png")
    make_enemies_sheet(art / "windmill_enemies.png")
    make_props_sheet(art / "windmill_props.png")
    make_windmill_tower(art / "windmill_tower.png", art / "windmill_sails.png")
    make_parallax(art)
    make_cover(art, art / "windmill_cover.png")
    make_bgm(assets / "windmill_bgm.wav")
    print("Generated Windmill Trail assets in", assets)


if __name__ == "__main__":
    main()
